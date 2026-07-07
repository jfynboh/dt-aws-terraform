# Unit tests for the aws-ingest submodule in isolation (mocked aws, plan-only).
# Each run targets the submodule directly so its resources are addressable.
# region is passed explicitly (v6 enhanced region support; no data source).

mock_provider "aws" {}

run "endpoints_built_from_env_and_dac" {
  command = plan
  module {
    source = "./modules/aws-ingest"
  }
  variables {
    name_prefix    = "acme"
    region         = "us-east-1"
    environment_id = "abc12345"
    ingest_token   = "dt0c01.AAAAAAAA.BBBBBBBB"
    enable_events  = true
    enable_logs    = true
  }

  assert {
    condition     = aws_cloudwatch_event_api_destination.dynatrace[0].invocation_endpoint == "https://abc12345.da.dynatrace.com/api/aws/eventbridge/v1/events"
    error_message = "events API destination endpoint is incorrect"
  }

  assert {
    condition     = aws_kinesis_firehose_delivery_stream.logs[0].http_endpoint_configuration[0].url == "https://abc12345.da.dynatrace.com/api/aws/firehose/v1/logs"
    error_message = "Firehose HTTP endpoint URL is incorrect"
  }

  assert {
    condition     = aws_kinesis_firehose_delivery_stream.logs[0].http_endpoint_configuration[0].retry_duration == 7200
    error_message = "Firehose retry_duration must be 7200s (matches da-aws v0.8.4)"
  }

  assert {
    condition     = aws_cloudwatch_event_target.dynatrace[0].retry_policy[0].maximum_retry_attempts == 185
    error_message = "events target retry must be 185 attempts"
  }

  # Region flows into the resource and the (global) IAM role name suffix.
  assert {
    condition     = aws_kinesis_firehose_delivery_stream.logs[0].region == "us-east-1"
    error_message = "Firehose should be created in the passed region"
  }
  assert {
    condition     = aws_iam_role.firehose_delivery[0].name == "acme-firehose-delivery-us-east-1"
    error_message = "IAM role names must carry a region suffix to avoid global collisions"
  }
}

run "respects_custom_dac_url" {
  command = plan
  module {
    source = "./modules/aws-ingest"
  }
  variables {
    region         = "eu-central-1"
    environment_id = "abc12345"
    dac_url        = "sprint.da.dynatracelabs.com"
    ingest_token   = "dt0c01.AAAAAAAA.BBBBBBBB"
    enable_logs    = true
  }

  assert {
    condition     = aws_kinesis_firehose_delivery_stream.logs[0].http_endpoint_configuration[0].url == "https://abc12345.sprint.da.dynatracelabs.com/api/aws/firehose/v1/logs"
    error_message = "dac_url override should flow into the Firehose endpoint"
  }
}

run "disabled_creates_no_ingest_resources" {
  command = plan
  module {
    source = "./modules/aws-ingest"
  }
  variables {
    region         = "us-east-1"
    environment_id = "abc12345"
    ingest_token   = "dt0c01.AAAAAAAA.BBBBBBBB"
    enable_events  = false
    enable_logs    = false
  }

  assert {
    condition     = length(aws_kinesis_firehose_delivery_stream.logs) == 0
    error_message = "no Firehose when enable_logs = false"
  }
  assert {
    condition     = length(aws_cloudwatch_event_rule.dynatrace) == 0
    error_message = "no EventBridge rule when enable_events = false"
  }
  assert {
    condition     = length(aws_s3_bucket.backup) == 0
    error_message = "no S3 backup bucket when enable_logs = false"
  }
}

run "logs_enabled_requires_environment_id" {
  command = plan
  module {
    source = "./modules/aws-ingest"
  }
  variables {
    region         = "us-east-1"
    environment_id = null
    ingest_token   = "dt0c01.AAAAAAAA.BBBBBBBB"
    enable_logs    = true
  }
  expect_failures = [aws_kinesis_firehose_delivery_stream.logs]
}
