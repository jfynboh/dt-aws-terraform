output "firehose_delivery_stream_arn" {
  description = "ARN of the Firehose logs delivery stream (use as the destination when creating CloudWatch Logs subscription filters)"
  value       = var.enable_logs ? aws_kinesis_firehose_delivery_stream.logs[0].arn : null
}

output "cloudwatch_logs_role_arn" {
  description = "ARN of the IAM role CloudWatch Logs assumes to write to the Firehose (use as the role when creating subscription filters)"
  value       = var.enable_logs ? aws_iam_role.cwlogs_to_firehose[0].arn : null
}

output "s3_backup_bucket" {
  description = "Name of the Firehose failed-data S3 backup bucket"
  value       = var.enable_logs ? aws_s3_bucket.backup[0].id : null
}

output "logs_ingest_token_secret_arn" {
  description = "ARN of the Secrets Manager secret storing the Dynatrace logs ingest token (created or external)"
  value       = var.enable_logs ? local.effective_logs_secret_arn : null
}

output "logs_kms_key_alias_name" {
  description = "Name of the KMS alias for the Dynatrace logs encryption key (null when use_cmk = false or an existing key was supplied)"
  value       = local.create_kms ? aws_kms_alias.logs[0].name : null
}

output "events_rule_arn" {
  description = "ARN of the EventBridge rule forwarding events to Dynatrace"
  value       = var.enable_events ? aws_cloudwatch_event_rule.dynatrace[0].arn : null
}

output "events_api_destination_arn" {
  description = "ARN of the EventBridge API destination targeting Dynatrace"
  value       = var.enable_events ? aws_cloudwatch_event_api_destination.dynatrace[0].arn : null
}
