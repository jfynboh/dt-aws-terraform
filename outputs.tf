output "connection_id" {
  description = "Dynatrace AWS connection object ID (used as the IAM role ExternalId)"
  value       = dynatrace_aws_connection.this.id
}

output "monitoring_role_arn" {
  description = "ARN of the Dynatrace monitoring IAM role"
  value       = aws_iam_role.dynatrace_monitoring.arn
}

output "monitoring_role_name" {
  description = "Name of the Dynatrace monitoring IAM role"
  value       = aws_iam_role.dynatrace_monitoring.name
}

output "external_id" {
  description = "ExternalId enforced by the monitoring role trust policy (= the connection object ID)"
  value       = dynatrace_aws_connection.this.id
}

output "monitoring_config_id" {
  description = "Dynatrace da-aws monitoring configuration ID"
  value       = dynatrace_hub_extension_v2_config.aws_connection.id
}

output "logs_firehose_arns" {
  description = "Per-region Firehose delivery stream ARNs (destinations for CloudWatch Logs subscription filters)"
  value       = { for r, m in module.ingest : r => m.firehose_delivery_stream_arn if m.firehose_delivery_stream_arn != null }
}

output "logs_subscription_role_arns" {
  description = "Per-region IAM role ARNs for CloudWatch Logs subscription filters"
  value       = { for r, m in module.ingest : r => m.cloudwatch_logs_role_arn if m.cloudwatch_logs_role_arn != null }
}

output "events_rule_arns" {
  description = "Per-region EventBridge rule ARNs forwarding events to Dynatrace"
  value       = { for r, m in module.ingest : r => m.events_rule_arn if m.events_rule_arn != null }
}

output "logs_backup_buckets" {
  description = "Per-region Firehose failed-data S3 backup bucket names"
  value       = { for r, m in module.ingest : r => m.s3_backup_bucket if m.s3_backup_bucket != null }
}
