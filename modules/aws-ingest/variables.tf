# Reusable per-region Dynatrace ingest submodule.
# Instantiate once per AWS region (via provider aliases) from the root module.
# Each instance creates EventBridge events ingest and/or a Firehose logs stream
# in the region of the aws provider passed to it.

variable "name_prefix" {
  description = "Prefix for resource names (e.g. \"dynatrace\")"
  type        = string
  default     = "dynatrace"
}

variable "environment_id" {
  description = "Dynatrace environment ID (first label of the env URL, e.g. abc12345)"
  type        = string
  default     = null
  nullable    = true
}

variable "region" {
  description = "AWS region this module instance deploys into (used for region-suffixed IAM names and KMS policy). Passed explicitly so the submodule needs no aws_region data source."
  type        = string
}

variable "account_id" {
  description = "AWS account ID (used in the CMK key policy). Passed from the root so the submodule needs no aws_caller_identity data source."
  type        = string
  default     = ""
}

variable "partition" {
  description = "AWS partition (aws, aws-us-gov, aws-cn) for ARNs in the CMK key policy"
  type        = string
  default     = "aws"
}

variable "dac_url" {
  description = "Dynatrace Data Acquisition host. SaaS (live/apps): da.dynatrace.com"
  type        = string
  default     = "da.dynatrace.com"
}

variable "ingest_token" {
  description = "Dynatrace ingest token (data-acquisition logs/events ingest scopes). Provide this OR the capability-specific secret ARN variable (exactly one)."
  type        = string
  sensitive   = true
  default     = null
  nullable    = true
}

variable "tags" {
  description = "Tags applied to created AWS resources"
  type        = map(string)
  default     = {}
}

# ---- Events ingest (EventBridge) ----

variable "enable_events" {
  description = "Create EventBridge events-ingest resources in this region"
  type        = bool
  default     = false
}

variable "event_sources" {
  description = "EventBridge event sources to forward (e.g. [\"aws.health\", \"aws.ec2\"])"
  type        = list(string)
  default     = ["aws.health"]
}

variable "event_bus_name" {
  description = "EventBridge bus to consume from. \"default\" uses the account default bus."
  type        = string
  default     = "default"
}

variable "events_token_secret_arn" {
  description = "ARN of an existing Secrets Manager secret holding the Dynatrace ingest token as JSON {\"api_key\":\"<token>\"}. Provide this OR ingest_token (exactly one) when enable_events = true."
  type        = string
  default     = null
  nullable    = true
}

# ---- Logs ingest (Firehose) ----

variable "enable_logs" {
  description = "Create the Firehose logs-ingest delivery stream in this region"
  type        = bool
  default     = false
}

variable "logs_auto_subscribe" {
  description = "Also create an account-level CloudWatch Logs subscription policy that streams all log groups to the Firehose. Off by default (you can subscribe specific groups using the exported role/stream ARNs)."
  type        = bool
  default     = false
}

variable "logs_subscription_filter_pattern" {
  description = "Filter pattern for the account-level subscription (empty = all log events). Only used when logs_auto_subscribe = true."
  type        = string
  default     = ""
}

variable "logs_backup_retention_days" {
  description = "Lifecycle expiration (days) for objects in the Firehose failed-data S3 backup bucket"
  type        = number
  default     = 14
}

variable "logs_token_secret_arn" {
  description = "ARN of an existing Secrets Manager secret holding the Dynatrace ingest token as JSON {\"api_key\":\"<token>\"}. Provide this OR ingest_token (exactly one) when enable_logs = true."
  type        = string
  default     = null
  nullable    = true
}

variable "logs_token_secret_kms_key_arn" {
  description = "ARN of the KMS CMK used to encrypt the secret specified in logs_token_secret_arn. Required when the external secret is encrypted with a CMK so that Firehose can decrypt it."
  type        = string
  default     = null
  nullable    = true
}

# ---- Encryption ----

variable "use_cmk" {
  description = "Encrypt logs secret/stream/bucket with a customer-managed KMS key"
  type        = bool
  default     = false
}

variable "kms_key_arn" {
  description = "Existing CMK ARN to use when use_cmk = true. If null, a key is created."
  type        = string
  default     = null
}

variable "stackset_execution_role_name" {
  description = "Name of the StackSet execution role to grant CMK key usage in the KMS key policy. Only relevant when deploying via StackSet with use_cmk = true. Leave null for standalone deployments."
  type        = string
  default     = null
  nullable    = true
}
