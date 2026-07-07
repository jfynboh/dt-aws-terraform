# Default-configuration tests: core resources present, ingest absent.
# Uses mocked providers; the core run applies (mock) so computed values
# (trust policy, outputs) are known for assertions.

# On `command = apply`, mock_provider generates random strings for computed
# attributes. Resources that validate ARN format (policy_arn, etc.) reject those,
# so supply valid-looking ARNs for the consumed `.arn` attributes.
mock_provider "aws" {
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/mock" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
}
mock_provider "dynatrace" {}

variables {
  connection_name        = "TestConn"
  aws_account_id         = "123456789012"
  monitored_regions      = ["us-east-1"]
  dynatrace_env_url      = "https://abc12345.live.dynatrace.com"
  monitoring_role_name   = "DynatraceMonitoringRole"
  logs_ingest_enabled    = false
  events_ingest_enabled  = false
  dynatrace_ingest_token = null
}

run "core_resources_and_no_ingest" {
  command = apply

  assert {
    condition     = aws_iam_role.dynatrace_monitoring.name == "DynatraceMonitoringRole"
    error_message = "monitoring role name should match monitoring_role_name"
  }

  assert {
    condition     = strcontains(aws_iam_role.dynatrace_monitoring.assume_role_policy, "314146291599")
    error_message = "trust policy must reference the Dynatrace AWS account 314146291599"
  }

  assert {
    condition     = dynatrace_hub_extension_v2_config.aws_connection.scope == "integration-aws"
    error_message = "monitoring config scope should default to integration-aws"
  }

  # Ingest disabled -> no module instances -> empty output maps.
  assert {
    condition     = length(output.logs_firehose_arns) == 0
    error_message = "no Firehose expected when logs_ingest_enabled is false"
  }

  assert {
    condition     = length(output.events_rule_arns) == 0
    error_message = "no EventBridge rule expected when events_ingest_enabled is false"
  }
}

run "honors_custom_role_name" {
  command   = plan
  variables { monitoring_role_name = "DT-Monitor-Custom" }

  assert {
    condition     = aws_iam_role.dynatrace_monitoring.name == "DT-Monitor-Custom"
    error_message = "monitoring_role_name override should be applied"
  }
  assert {
    condition     = aws_iam_policy.dynatrace_monitoring.name == "DT-Monitor-CustomPolicy"
    error_message = "policy name should derive from monitoring_role_name"
  }
}
