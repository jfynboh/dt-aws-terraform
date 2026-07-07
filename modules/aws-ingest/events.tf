# ===========================================================================
# Events ingest — EventBridge -> Dynatrace event ingest API
# Mirrors da-aws-stack-events.yaml (v1.0.8):
#   connection (API key Authorization: Bearer <token> + Dt-Tenant header)
#   -> API destination (.../api/aws/eventbridge/v1/events)
#   -> rule (event pattern by source) -> target (with invoke role)
#
# Regional resources set `region = var.region` (AWS provider v6 enhanced region
# support), so the root deploys to many regions with a single provider and no
# aliases. IAM roles are global and take no region argument.
#
# Token delivery: either an inline ingest_token or an existing Secrets Manager
# secret ARN (events_token_secret_arn). When using a secret ARN the token value
# is resolved at plan time via a data source (Terraform does not support
# CloudFormation {{resolve:secretsmanager:...}} dynamic references).
# ===========================================================================

# ---- Optional: resolve token from an existing Secrets Manager secret ------
data "aws_secretsmanager_secret_version" "events_token" {
  count     = var.enable_events && var.events_token_secret_arn != null ? 1 : 0
  secret_id = var.events_token_secret_arn
}

locals {
  events_count    = var.enable_events ? 1 : 0
  events_endpoint = var.environment_id != null ? "https://${var.environment_id}.${var.dac_url}/api/aws/eventbridge/v1/events" : null
  # The default bus is referenced implicitly (omit event_bus_name).
  custom_bus = var.event_bus_name == "default" ? null : var.event_bus_name
  # Resolve token: prefer inline value; fall back to value read from existing secret.
  events_token_value = var.ingest_token != null ? var.ingest_token : (
    length(data.aws_secretsmanager_secret_version.events_token) > 0
    ? jsondecode(data.aws_secretsmanager_secret_version.events_token[0].secret_string)["api_key"]
    : null
  )
}

resource "aws_cloudwatch_event_connection" "dynatrace" {
  count              = local.events_count
  region             = var.region
  name               = "${var.name_prefix}-events"
  authorization_type = "API_KEY"

  auth_parameters {
    api_key {
      key   = "Authorization"
      value = "Bearer ${local.events_token_value}"
    }

    invocation_http_parameters {
      header {
        key             = "Dt-Tenant"
        value           = var.environment_id
        is_value_secret = false
      }
    }
  }
}

resource "aws_cloudwatch_event_api_destination" "dynatrace" {
  count                            = local.events_count
  region                           = var.region
  name                             = "${var.name_prefix}-events"
  connection_arn                   = aws_cloudwatch_event_connection.dynatrace[0].arn
  invocation_endpoint              = local.events_endpoint
  http_method                      = "POST"
  invocation_rate_limit_per_second = 100

  lifecycle {
    precondition {
      condition     = var.environment_id != null
      error_message = "environment_id must be non-null when enable_events = true (the ingest endpoint URL is derived from it). Set dynatrace_env_url via tfvars or TF_VAR_."
    }
    precondition {
      condition     = (var.ingest_token != null) != (var.events_token_secret_arn != null)
      error_message = "Provide exactly one of ingest_token or events_token_secret_arn when enable_events = true."
    }
  }
}

# IAM roles are global — no region argument. The region suffix keeps the name
# unique across per-region module instances.
resource "aws_iam_role" "events_invoke" {
  count = local.events_count
  name  = "${var.name_prefix}-events-invoke-${var.region}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "events_invoke" {
  count = local.events_count
  name  = "invoke-api-destination"
  role  = aws_iam_role.events_invoke[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "events:InvokeApiDestination"
      Resource = aws_cloudwatch_event_api_destination.dynatrace[0].arn
    }]
  })
}

resource "aws_cloudwatch_event_rule" "dynatrace" {
  count          = local.events_count
  region         = var.region
  name           = "${var.name_prefix}-events"
  event_bus_name = local.custom_bus
  event_pattern  = jsonencode({ source = var.event_sources })
  tags           = var.tags
}

resource "aws_cloudwatch_event_target" "dynatrace" {
  count          = local.events_count
  region         = var.region
  rule           = aws_cloudwatch_event_rule.dynatrace[0].name
  target_id      = "dynatrace"
  event_bus_name = local.custom_bus
  arn            = aws_cloudwatch_event_api_destination.dynatrace[0].arn
  role_arn       = aws_iam_role.events_invoke[0].arn

  retry_policy {
    maximum_retry_attempts       = 185
    maximum_event_age_in_seconds = 86400
  }
}
