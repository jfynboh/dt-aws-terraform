# Resource-precondition tests for the root module (mocked providers).
# Variables are pinned so the operator's terraform.tfvars can't leak in.

# Valid-looking ARNs for the apply-based run (mock_provider otherwise generates
# random strings that fail the AWS provider's ARN-format validation).
mock_provider "aws" {
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/mock" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_cloudwatch_event_connection" {
    defaults = { arn = "arn:aws:events:us-east-1:123456789012:connection/mock/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_cloudwatch_event_api_destination" {
    defaults = { arn = "arn:aws:events:us-east-1:123456789012:api-destination/mock/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::mock-backup-bucket" }
  }
  mock_resource "aws_kinesis_firehose_delivery_stream" {
    defaults = { arn = "arn:aws:firehose:us-east-1:123456789012:deliverystream/mock" }
  }
}
mock_provider "dynatrace" {}

variables {
  connection_name        = "TestConn"
  aws_account_id         = "123456789012"
  monitored_regions      = ["us-east-1"]
  dynatrace_env_url      = "https://abc12345.live.dynatrace.com"
  logs_ingest_enabled    = false
  events_ingest_enabled  = false
  dynatrace_ingest_token = null
}

# Enabling ingest without an ingest token must fail the monitoring-config precondition.
run "ingest_requires_ingest_token" {
  command = plan
  variables {
    logs_ingest_enabled    = true
    dynatrace_ingest_token = null
  }
  expect_failures = [dynatrace_hub_extension_v2_config.aws_connection]
}

# With a token + valid URL, enabling ingest applies cleanly and produces ingest outputs.
# (apply so the computed Firehose/EventBridge ARNs are known for the assertions.)
run "ingest_ok_with_token_and_url" {
  command = apply
  variables {
    events_ingest_enabled  = true
    logs_ingest_enabled    = true
    dynatrace_ingest_token = "dt0c01.AAAAAAAA.BBBBBBBB"
  }
  assert {
    condition     = length(output.events_rule_arns) > 0
    error_message = "events rule should be created when events ingest is enabled"
  }
  assert {
    condition     = length(output.logs_firehose_arns) > 0
    error_message = "Firehose should be created when logs ingest is enabled"
  }
}
