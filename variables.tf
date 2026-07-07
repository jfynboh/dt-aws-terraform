# ===========================================================================
# Dynatrace environment / credentials
#
# Supply via terraform.tfvars, via TF_VAR_dynatrace_env_url /
# TF_VAR_dynatrace_api_token, or leave null to use the provider's native
# DYNATRACE_ENV_URL / DYNATRACE_API_TOKEN environment variables.
# ===========================================================================

variable "dynatrace_env_url" {
  description = "Dynatrace classic environment URL (https://<env-id>.live.dynatrace.com). Null = use the DYNATRACE_ENV_URL env var."
  type        = string
  default     = null

  validation {
    condition     = var.dynatrace_env_url == null || can(regex("^https://[a-zA-Z0-9.\\-]+\\.dynatrace\\.com$", coalesce(var.dynatrace_env_url, "x")))
    error_message = "dynatrace_env_url must be a valid Dynatrace URL, e.g. https://abc123.live.dynatrace.com."
  }
}

variable "dynatrace_api_token" {
  description = "Dynatrace API token (dt0c01...) with settings + extensions scopes. Null = use the DYNATRACE_API_TOKEN env var. Never commit a real value."
  type        = string
  default     = null
  sensitive   = true
}

variable "dynatrace_ingest_token" {
  description = "Dynatrace ingest token (data-acquisition logs/events ingest scopes). Required only when logs or events ingest is enabled. Used by the Firehose stream and EventBridge connection."
  type        = string
  default     = null
  sensitive   = true
}

# ===========================================================================
# Connection identity
# ===========================================================================

variable "connection_name" {
  description = "Human-readable name for this AWS connection (also the monitoring config description)"
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z][A-Za-z0-9-]*$", var.connection_name))
    error_message = "connection_name must start with a letter and contain only letters, numbers, and hyphens."
  }
}

variable "aws_account_id" {
  description = "12-digit AWS account ID being connected to Dynatrace"
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be exactly 12 digits."
  }
}

# ===========================================================================
# AWS deployment
# ===========================================================================

variable "aws_region" {
  description = "AWS region for the provider / deployment region reported to Dynatrace"
  type        = string
  default     = "us-east-1"

  validation {
    condition     = can(regex("^[a-z]{2}-[a-z]+-[0-9]$", var.aws_region))
    error_message = "aws_region must follow the AWS region format, e.g. us-east-1."
  }
}

variable "monitored_regions" {
  description = "AWS regions Dynatrace will monitor. Must include us-east-1 for global topology."
  type        = list(string)

  validation {
    condition     = length(var.monitored_regions) > 0
    error_message = "At least one monitored region is required."
  }

  validation {
    condition     = contains(var.monitored_regions, "us-east-1")
    error_message = "monitored_regions must include us-east-1 — the topology service polls global AWS resources there."
  }

  validation {
    condition     = alltrue([for r in var.monitored_regions : can(regex("^[a-z]{2}-[a-z]+-[0-9]$", trimspace(r)))])
    error_message = "Each monitored region must follow the AWS region format, e.g. us-east-1."
  }
}

# ===========================================================================
# IAM monitoring role
# ===========================================================================

variable "monitoring_role_name" {
  description = "Name of the Dynatrace monitoring IAM role (and prefix for its two managed policies)"
  type        = string
  default     = "DynatraceMonitoringRole"
}

variable "permissions_boundary_arn" {
  description = "Optional IAM permissions boundary ARN to attach to the monitoring role"
  type        = string
  default     = null
}

variable "monitoring_role_path" {
  description = "IAM path for the monitoring role and its managed policies"
  type        = string
  default     = "/"

  validation {
    condition     = can(regex("^/.*/$|^/$", var.monitoring_role_path))
    error_message = "monitoring_role_path must begin and end with a forward slash (e.g. \"/\" or \"/dynatrace/\")."
  }
}

variable "monitoring_role_max_session_duration" {
  description = "Maximum session duration (seconds) for the monitoring role (3600–43200)"
  type        = number
  default     = 3600

  validation {
    condition     = var.monitoring_role_max_session_duration >= 3600 && var.monitoring_role_max_session_duration <= 43200
    error_message = "monitoring_role_max_session_duration must be between 3600 and 43200 seconds."
  }
}

variable "dynatrace_aws_account_id" {
  description = "Dynatrace's AWS account ID that assumes the monitoring role (do not change unless instructed by Dynatrace)"
  type        = string
  default     = "314146291599"
}

variable "tags" {
  description = "Tags applied to created AWS resources"
  type        = map(string)
  default     = {}
}

# ===========================================================================
# Monitoring configuration
# ===========================================================================

variable "monitoring_config_scope" {
  description = "Dynatrace scope for the da-aws monitoring configuration"
  type        = string
  default     = "integration-aws"
}

variable "feature_sets" {
  description = "da-aws extension feature sets to enable"
  type        = list(string)
  default = [
    "ApiGateway_essential",
    "ApplicationELB_essential",
    "AutoScaling_essential",
    "CloudFront_essential",
    "DynamoDB_essential",
    "EBS_essential",
    "EC2_essential",
    "ECR_essential",
    "ECS_essential",
    "EFS_essential",
    "ELB_essential",
    "ElastiCache_essential",
    "Firehose_essential",
    "Lambda_essential",
    "NATGateway_essential",
    "NetworkELB_essential",
    "PrivateLinkEndpoints_essential",
    "PrivateLinkServices_essential",
    "RDS_essential",
    "Route53_essential",
    "S3_essential",
    "SNS_essential",
    "SQS_essential",
  ]
}

# ===========================================================================
# Push-based ingest (logs via Firehose, events via EventBridge)
#
# By default the module deploys ingest infrastructure to the provider's region
# (var.aws_region) only. To deploy to additional regions, add provider aliases
# and extra module "ingest_<region>" blocks (see ingest.tf), and list those
# regions in *_ingest_regions so the Dynatrace config advertises them.
# Requires dynatrace_ingest_token when either is enabled.
# ===========================================================================

variable "logs_ingest_enabled" {
  description = "Enable push-based CloudWatch Logs ingest via Firehose"
  type        = bool
  default     = false
}

variable "logs_ingest_regions" {
  description = "Regions to deploy Firehose log ingest into (and report to Dynatrace); defaults to monitored_regions when empty"
  type        = list(string)
  default     = []

  # Allow-list from da-aws-activation.yaml Rules (v0.8.4). AWS may add regions
  # in newer template versions; widen this list if Dynatrace supports more.
  validation {
    condition = alltrue([for r in var.logs_ingest_regions : contains([
      "af-south-1", "ap-east-1", "ap-east-2", "ap-northeast-1", "ap-northeast-2", "ap-northeast-3",
      "ap-south-1", "ap-south-2", "ap-southeast-1", "ap-southeast-2", "ap-southeast-3", "ap-southeast-4",
      "ap-southeast-5", "ap-southeast-6", "ap-southeast-7", "ca-central-1", "ca-west-1", "eu-central-1",
      "eu-central-2", "eu-north-1", "eu-south-1", "eu-south-2", "eu-west-1", "eu-west-2", "eu-west-3",
      "il-central-1", "me-central-1", "me-south-1", "mx-central-1", "sa-east-1", "us-east-1", "us-east-2",
      "us-west-1", "us-west-2"
    ], r)])
    error_message = "logs_ingest_regions contains a region not supported for Dynatrace Firehose log ingest (per da-aws v0.8.4)."
  }
}

variable "logs_auto_subscribe" {
  description = "Create an account-level CloudWatch Logs subscription that streams all log groups to the Firehose (excludes the Firehose's own diagnostic group). Off by default; otherwise subscribe specific groups using the module's exported role/stream ARNs."
  type        = bool
  default     = false
}

variable "logs_subscription_filter_pattern" {
  description = "Filter pattern for the account-level subscription (empty = all events). Only used when logs_auto_subscribe = true."
  type        = string
  default     = ""
}

variable "events_ingest_enabled" {
  description = "Enable EventBridge events ingest"
  type        = bool
  default     = false
}

variable "events_ingest_regions" {
  description = "Regions to deploy EventBridge events ingest into (and report to Dynatrace); defaults to monitored_regions when empty. Note: events support fewer regions than logs — set this explicitly if monitored_regions includes an events-unsupported region."
  type        = list(string)
  default     = []

  # Allow-list from da-aws-activation.yaml Rules (v0.8.4). Smaller than the logs
  # list — events ingest needs EventBridge API destination support in-region.
  validation {
    condition = alltrue([for r in var.events_ingest_regions : contains([
      "af-south-1", "ap-east-1", "ap-northeast-1", "ap-northeast-2", "ap-northeast-3", "ap-south-1",
      "ap-south-2", "ap-southeast-1", "ap-southeast-2", "ap-southeast-3", "ca-central-1", "eu-central-1",
      "eu-central-2", "eu-north-1", "eu-south-1", "eu-south-2", "eu-west-1", "eu-west-2", "eu-west-3",
      "me-central-1", "me-south-1", "sa-east-1", "us-east-1", "us-east-2", "us-west-1", "us-west-2"
    ], r)])
    error_message = "events_ingest_regions contains a region not supported for Dynatrace EventBridge events ingest (per da-aws v0.8.4; events supports fewer regions than logs)."
  }
}

variable "event_sources" {
  description = "EventBridge event sources to forward to Dynatrace"
  type        = list(string)
  default     = ["aws.health"]
}

variable "event_bus_name" {
  description = "EventBridge bus to consume from (\"default\" = account default bus)"
  type        = string
  default     = "default"
}

# ===========================================================================
# Dynatrace Data Acquisition endpoint + encryption
# ===========================================================================

variable "dac_url" {
  description = "Dynatrace Data Acquisition host for ingest endpoints. SaaS (live/apps) = da.dynatrace.com; dev/sprint use *.da.dynatracelabs.com."
  type        = string
  default     = "da.dynatrace.com"
}

variable "use_cmk" {
  description = "Encrypt the logs Firehose secret/stream and S3 backup with a customer-managed KMS key"
  type        = bool
  default     = false
}

variable "kms_key_arn" {
  description = "Existing CMK ARN to use when use_cmk = true. If null, a key is created per ingest region."
  type        = string
  default     = null
}

# ===========================================================================
# Tag enrichment & filtering
# ===========================================================================

variable "tag_enrichment_keys" {
  description = "AWS tag keys whose values are added as dimensions on all ingested metrics and Smartscape nodes (0–20)"
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.tag_enrichment_keys) <= 20
    error_message = "tag_enrichment_keys supports at most 20 tag keys."
  }
}

variable "tag_filtering_rules" {
  description = "Include/exclude AWS resources by tag (0–10 rules). Evaluated before featureSet/namespace config."
  type = list(object({
    key       = string
    value     = string
    condition = string
  }))
  default = []

  validation {
    condition     = length(var.tag_filtering_rules) <= 10
    error_message = "tag_filtering_rules supports at most 10 rules."
  }

  validation {
    condition     = alltrue([for r in var.tag_filtering_rules : contains(["INCLUDE", "EXCLUDE"], r.condition)])
    error_message = "tag_filtering_rules condition must be INCLUDE or EXCLUDE."
  }
}

variable "dt_attributes_enrichment" {
  description = "Map AWS resource tags (or literal strings) to Dynatrace enrichment labels. Each entry must have exactly one of tag_key or literal."
  type = map(object({
    tag_key = optional(string)
    literal = optional(string)
  }))
  default = {}

  validation {
    condition = alltrue([
      for v in var.dt_attributes_enrichment : (v.tag_key != null && v.literal == null) || (v.tag_key == null && v.literal != null)
    ])
    error_message = "Each dt_attributes_enrichment entry must have exactly one of tag_key or literal set."
  }
}

# ===========================================================================
# Advanced metric ingest — custom namespaces
#
# Covers two advanced use cases (see docs.dynatrace.com CloudWatch metrics):
#   CUSTOM_AWS  — "Ingest any AWS metric": any CloudWatch namespace/metric not
#                 covered by the built-in feature sets (e.g. AWS/Usage, or a
#                 service Dynatrace hasn't natively modelled yet).
#   CUSTOM      — "Ingest custom (user-instrumented) metrics": CloudWatch custom
#                 metrics published by your own application via the AWS SDK.
#
# IMPORTANT: These metrics are NOT entity-linked, NOT enriched with cloud
# metadata, and NOT viewable in Clouds or metric tiles. They are queryable
# via DQL and usable in custom dashboards and alert notifications only.
#
# Schema limits: max 100 namespaces, max 100 metrics per namespace.
# ===========================================================================

variable "custom_namespaces" {
  description = <<-EOT
    Advanced CloudWatch metric ingest via custom namespaces.
    Each entry maps to one dynatrace.datasource.aws:namespace object in the da-aws payload.
    Use type = "CUSTOM_AWS" for any AWS CloudWatch metric not covered by feature sets,
    or type = "CUSTOM" for user-instrumented CloudWatch custom metrics.
    Max 100 namespaces; max 100 metrics per namespace (ignored when auto_discovery_enabled = true).
  EOT

  type = list(object({
    namespace              = string
    auto_discovery_enabled = optional(bool, true)
    ingest_delay           = optional(number)
    metrics = optional(list(object({
      name                   = string
      unit                   = string
      type                   = string
      dimensions             = optional(set(string), [])
      aggregations           = optional(set(string), [])
      use_custom_aggregation = optional(bool, false)
      custom_aggregation     = optional(string)
    })), [])
  }))

  default = []

  validation {
    condition     = length(var.custom_namespaces) <= 100
    error_message = "custom_namespaces supports at most 100 namespace entries."
  }

  validation {
    condition = alltrue([
      for ns in var.custom_namespaces : length(ns.metrics) <= 100
    ])
    error_message = "Each namespace in custom_namespaces supports at most 100 metrics."
  }

  validation {
    condition = alltrue([
      for ns in var.custom_namespaces :
      ns.auto_discovery_enabled == true || length(ns.metrics) > 0
    ])
    error_message = "custom_namespaces: metrics must be non-empty when auto_discovery_enabled is false."
  }

  validation {
    condition = alltrue(flatten([
      for ns in var.custom_namespaces : [
        for m in ns.metrics : contains(["CUSTOM_AWS", "CUSTOM", "ESSENTIAL_PLUS"], m.type)
      ]
    ]))
    error_message = "custom_namespaces metric type must be one of: CUSTOM_AWS, CUSTOM, ESSENTIAL_PLUS."
  }

  validation {
    condition = alltrue(flatten([
      for ns in var.custom_namespaces : [
        for m in ns.metrics : contains([
          "Seconds", "Microseconds", "Milliseconds",
          "Bytes", "Kilobytes", "Megabytes", "Gigabytes", "Terabytes",
          "Bits", "Kilobits", "Megabits", "Gigabits", "Terabits",
          "Percent", "Count",
          "Bytes/Second", "Kilobytes/Second", "Megabytes/Second", "Gigabytes/Second", "Terabytes/Second",
          "Bits/Second", "Kilobits/Second", "Megabits/Second", "Gigabits/Second", "Terabits/Second",
          "Count/Second", "None"
        ], m.unit)
      ]
    ]))
    error_message = "custom_namespaces metric unit must be a valid CloudWatch unit (e.g. Count, Percent, Bytes, Milliseconds, None)."
  }

  validation {
    condition = alltrue(flatten([
      for ns in var.custom_namespaces : [
        for m in ns.metrics : (
          m.use_custom_aggregation == true ? m.custom_aggregation != null : true
        )
      ]
    ]))
    error_message = "custom_namespaces: custom_aggregation must be set when use_custom_aggregation is true."
  }

  validation {
    condition = alltrue(flatten([
      for ns in var.custom_namespaces : [
        for m in ns.metrics : alltrue([
          for a in m.aggregations : contains(["Sum", "Minimum", "Maximum", "SampleCount"], a)
        ])
      ]
    ]))
    error_message = "custom_namespaces metric aggregations must be one of: Sum, Minimum, Maximum, SampleCount."
  }
}
