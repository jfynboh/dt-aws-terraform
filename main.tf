# ===========================================================================
# Dynatrace AWS monitoring configuration (da-aws extension)
#
# ===========================================================================

locals {
  extension_name    = "com.dynatrace.extension.da-aws"
  extension_version = "1.0.0"

  # Environment ID = first DNS label of the Dynatrace env URL
  # (https://<env-id>.live.dynatrace.com -> <env-id>). Mirrors the split logic
  # the Dynatrace CFN template uses, avoiding regex return-type ambiguity.
  # Null when the URL is supplied only via the provider's DYNATRACE_ENV_URL env
  # var (not visible to Terraform); the env-id role tag is then omitted.
  environment_id = var.dynatrace_env_url != null ? split(".", split("://", var.dynatrace_env_url)[1])[0] : null

  env_id_tag = local.environment_id != null ? { "Dynatrace:EnvironmentID" = local.environment_id } : {}

  # Regions that actually receive ingest infrastructure. Empty when the capability
  # is disabled; otherwise the explicit list, or all monitored_regions by default
  # (ingest follows what you monitor unless you narrow it explicitly).
  effective_logs_regions = var.logs_ingest_enabled ? (
    length(var.logs_ingest_regions) > 0 ? var.logs_ingest_regions : var.monitored_regions
  ) : []
  effective_events_regions = var.events_ingest_enabled ? (
    length(var.events_ingest_regions) > 0 ? var.events_ingest_regions : var.monitored_regions
  ) : []

  # Union of regions needing any ingest — drives the single for_each in ingest.tf.
  ingest_regions = toset(concat(local.effective_logs_regions, local.effective_events_regions))

  # Dynatrace-supported ingest regions (from da-aws CFN Rules v0.8.4). Used by the
  # plan-time guards below so an unsupported *effective* region (e.g. inherited
  # from monitored_regions) fails at plan, not apply. Widen if Dynatrace adds support.
  logs_supported_regions = [
    "af-south-1", "ap-east-1", "ap-east-2", "ap-northeast-1", "ap-northeast-2", "ap-northeast-3",
    "ap-south-1", "ap-south-2", "ap-southeast-1", "ap-southeast-2", "ap-southeast-3", "ap-southeast-4",
    "ap-southeast-5", "ap-southeast-6", "ap-southeast-7", "ca-central-1", "ca-west-1", "eu-central-1",
    "eu-central-2", "eu-north-1", "eu-south-1", "eu-south-2", "eu-west-1", "eu-west-2", "eu-west-3",
    "il-central-1", "me-central-1", "me-south-1", "mx-central-1", "sa-east-1", "us-east-1", "us-east-2",
    "us-west-1", "us-west-2",
  ]
  events_supported_regions = [
    "af-south-1", "ap-east-1", "ap-northeast-1", "ap-northeast-2", "ap-northeast-3", "ap-south-1",
    "ap-south-2", "ap-southeast-1", "ap-southeast-2", "ap-southeast-3", "ca-central-1", "eu-central-1",
    "eu-central-2", "eu-north-1", "eu-south-1", "eu-south-2", "eu-west-1", "eu-west-2", "eu-west-3",
    "me-central-1", "me-south-1", "sa-east-1", "us-east-1", "us-east-2", "us-west-1", "us-west-2",
  ]

  # Effective regions that are NOT supported (empty = all good).
  unsupported_logs_regions   = [for r in local.effective_logs_regions : r if !contains(local.logs_supported_regions, r)]
  unsupported_events_regions = [for r in local.effective_events_regions : r if !contains(local.events_supported_regions, r)]

  dt_attributes_enrichment_encoded = {
    for k, v in var.dt_attributes_enrichment : k => (
      v.tag_key != null ? { tagKey = v.tag_key } : { literal = v.literal }
    )
  }

  # Transform snake_case variable to camelCase expected by the da-aws API schema.
  # ingestDelay and customAggregation are omitted entirely when not set, matching
  # the schema's nullable/precondition behaviour.
  custom_namespaces_encoded = [
    for ns in var.custom_namespaces : merge(
      {
        namespace            = ns.namespace
        autoDiscoveryEnabled = ns.auto_discovery_enabled
        metrics = [
          for m in ns.metrics : merge(
            {
              name         = m.name
              unit         = m.unit
              type         = m.type
              dimensions   = m.dimensions
              aggregations = m.aggregations
            },
            m.use_custom_aggregation ? {
              useCustomAggregation = true
              customAggregation    = m.custom_aggregation
            } : {}
          )
        ]
      },
      ns.ingest_delay != null ? { ingestDelay = ns.ingest_delay } : {}
    )
  ]
}

resource "dynatrace_hub_extension_v2_config" "aws_connection" {
  name  = local.extension_name
  scope = var.monitoring_config_scope

  value = jsonencode({
    enabled           = true
    activationContext = "DATA_ACQUISITION"
    description       = var.connection_name
    version           = local.extension_version
    featureSets       = var.feature_sets

    aws = {
      credentials = [
        {
          description = var.connection_name
          # Registered natively, so the connection is live immediately.
          enabled = true
          # The connection object id from connection.tf (replaces the "*"
          # placeholder that the CFN Lambda used to resolve).
          connectionId = dynatrace_aws_connection.this.id
          accountId    = var.aws_account_id
        }
      ]

      regionFiltering  = var.monitored_regions
      deploymentRegion = var.aws_region
      deploymentScope  = "SINGLE_ACCOUNT"

      # We provision the IAM role ourselves (connection.tf), so this is a
      # MANUAL deployment that is already COMPLETE.
      deploymentMode            = "MANUAL"
      manualDeploymentStatus    = "COMPLETE"
      automatedDeploymentStatus = "NA"

      configurationMode = "QUICK_START"

      smartscapeConfiguration = {
        enabled = true
      }

      metricsConfiguration = {
        enabled = true
        regions = var.monitored_regions
      }

      cloudWatchLogsConfiguration = {
        enabled = var.logs_ingest_enabled
        regions = var.logs_ingest_enabled ? local.effective_logs_regions : []
      }

      eventsConfiguration = {
        enabled = var.events_ingest_enabled
        regions = var.events_ingest_enabled ? local.effective_events_regions : []
      }

      # API-written fields kept explicit to prevent perpetual drift.
      tagEnrichment        = var.tag_enrichment_keys
      tagFiltering         = var.tag_filtering_rules
      dtLabelsEnrichment   = local.dt_attributes_enrichment_encoded
      namespaces           = local.custom_namespaces_encoded
    }
  })

  # ignore_changes=[value] absorbs the Dynatrace API's server-side normalization
  # of the JSON (reordering/defaults) so there is no perpetual diff.
  #
  # TRADE-OFF (day-2 updates): because the entire value is ignored, later edits
  # to feature_sets, monitored_regions, or toggling logs/events ingest will NOT
  # be pushed to Dynatrace through a normal apply. To push a config change, force
  # replacement:
  #   terraform apply -replace=dynatrace_hub_extension_v2_config.aws_connection
  # (Replacement re-creates the monitoring config; the connection/role are
  # untouched, so monitoring continues.)
  lifecycle {
    ignore_changes = [value]

    precondition {
      condition     = !(var.logs_ingest_enabled || var.events_ingest_enabled) || var.dynatrace_ingest_token != null
      error_message = "dynatrace_ingest_token is required when logs_ingest_enabled or events_ingest_enabled is true."
    }

    precondition {
      condition     = !(var.logs_ingest_enabled || var.events_ingest_enabled) || var.dynatrace_env_url != null
      error_message = "dynatrace_env_url must be set via tfvars or TF_VAR_dynatrace_env_url (not just the DYNATRACE_ENV_URL provider env var) when ingest is enabled, so the environment ID can be derived for the ingest endpoints."
    }

    precondition {
      condition     = length(local.unsupported_logs_regions) == 0
      error_message = "logs ingest would deploy to region(s) Dynatrace doesn't support for Firehose log ingest: ${join(", ", local.unsupported_logs_regions)}. Set logs_ingest_regions to a supported subset (these came from monitored_regions by default)."
    }

    precondition {
      condition     = length(local.unsupported_events_regions) == 0
      error_message = "events ingest would deploy to region(s) without EventBridge API destination support: ${join(", ", local.unsupported_events_regions)}. Set events_ingest_regions to a supported subset (events supports fewer regions than logs; these came from monitored_regions by default)."
    }
  }

  # Create the ingest infrastructure before Dynatrace advertises those regions.
  depends_on = [dynatrace_aws_connection_role_arn.this, module.ingest]
}
