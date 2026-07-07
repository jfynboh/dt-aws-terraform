# ===========================================================================
# Logs ingest — CloudWatch Logs -> Firehose -> Dynatrace logs ingest API
# Mirrors da-aws-stack-logs.yaml (v1.0.8):
#   Firehose (DirectPut, http endpoint .../api/aws/firehose/v1/logs, GZIP,
#   buffer 1MiB/60s, retry 7200s, failed-data-only S3 backup) + delivery role,
#   diagnostic log group, S3 backup bucket, and a CloudWatch->Firehose role for
#   subscription filters. Optional account-level auto-subscription.
#
# Regional resources set `region = var.region` (AWS provider v6 enhanced region
# support); IAM roles are global. region/account_id/partition are passed by the
# root, so this submodule needs no aws_region/aws_caller_identity data sources.
#
# Token delivery: either an inline token (stored in a new Secrets Manager secret)
# or an existing Secrets Manager secret ARN (logs_token_secret_arn). The Firehose
# secrets_manager_configuration block retrieves it at delivery time; the delivery
# role holds secretsmanager:GetSecretValue. When the external secret is encrypted
# with a CMK, supply its ARN in logs_token_secret_kms_key_arn so Firehose can
# decrypt it.
# ===========================================================================

locals {
  logs_count             = var.enable_logs ? 1 : 0
  logs_endpoint          = var.environment_id != null ? "https://${var.environment_id}.${var.dac_url}/api/aws/firehose/v1/logs" : null
  create_kms             = var.enable_logs && var.use_cmk && var.kms_key_arn == null
  kms_arn                = var.use_cmk ? (var.kms_key_arn != null ? var.kms_key_arn : try(aws_kms_key.logs[0].arn, null)) : null
  diag_lg_name           = "/aws/datafirehose/${var.name_prefix}-logs"
  create_logs_secret     = var.enable_logs && var.logs_token_secret_arn == null
  effective_logs_secret_arn = var.logs_token_secret_arn != null ? var.logs_token_secret_arn : try(aws_secretsmanager_secret.logs_token[0].arn, null)
  external_secret_uses_kms  = var.logs_token_secret_arn != null && var.logs_token_secret_kms_key_arn != null
}

# ---- Optional customer-managed key ----------------------------------------
resource "aws_kms_key" "logs" {
  count       = local.create_kms ? 1 : 0
  region      = var.region
  description = "Dynatrace Data Acquisition logs encryption key"
  tags        = merge(var.tags, { "dt:CreatedBy" = "Dynatrace", "dt:EnvironmentID" = coalesce(var.environment_id, "") })

  policy = jsonencode({
    Version = "2012-10-17"
    Id      = "dynatrace-log-key-policy"
    Statement = concat(
      [
        {
          Sid       = "EnableIAMUserPermissions"
          Effect    = "Allow"
          Principal = { AWS = "arn:${var.partition}:iam::${var.account_id}:root" }
          Action    = "kms:*"
          Resource  = "*"
        }
      ],
      var.stackset_execution_role_name != null ? [
        {
          Sid       = "AllowStackSetExecutionRole"
          Effect    = "Allow"
          Principal = { AWS = "arn:${var.partition}:iam::${var.account_id}:role/${var.stackset_execution_role_name}" }
          Action    = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:CreateGrant", "kms:DescribeKey"]
          Resource  = "*"
        }
      ] : [],
      [
        {
          Sid       = "AllowCloudWatchLogs"
          Effect    = "Allow"
          Principal = { Service = "logs.${var.region}.amazonaws.com" }
          Action    = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:CreateGrant", "kms:DescribeKey"]
          Resource  = "*"
          Condition = {
            ArnLike    = { "kms:EncryptionContext:aws:logs:arn" = "arn:${var.partition}:logs:${var.region}:${var.account_id}:log-group:/aws/datafirehose/dynatrace/*" }
            StringEquals = { "aws:SourceAccount" = var.account_id }
          }
        },
        {
          Sid    = "AllowAWSServices"
          Effect = "Allow"
          Principal = {
            Service = ["firehose.amazonaws.com", "s3.amazonaws.com", "secretsmanager.amazonaws.com"]
          }
          Action   = ["kms:Decrypt", "kms:GenerateDataKey", "kms:CreateGrant"]
          Resource = "*"
          Condition = {
            StringEquals = { "aws:SourceAccount" = var.account_id }
            StringEqualsIfExists = {
              "kms:ViaService" = [
                "firehose.${var.region}.amazonaws.com",
                "s3.${var.region}.amazonaws.com",
                "secretsmanager.${var.region}.amazonaws.com"
              ]
            }
            ArnLikeIfExists = {
              "kms:EncryptionContext:aws:s3:arn"  = "arn:${var.partition}:s3:::dynatrace-logs-backup-*"
              "kms:EncryptionContext:SecretARN"    = "arn:${var.partition}:secretsmanager:${var.region}:${var.account_id}:secret:/dynatrace/*"
            }
          }
        }
      ]
    )
  })
}

resource "aws_kms_alias" "logs" {
  count         = local.create_kms ? 1 : 0
  name          = "alias/dynatrace/${coalesce(var.environment_id, "default")}/keys/aws/ingest/${var.region}"
  target_key_id = aws_kms_key.logs[0].key_id
}

# ---- Firehose failed-data backup bucket -----------------------------------
resource "aws_s3_bucket" "backup" {
  count         = local.logs_count
  region        = var.region
  bucket_prefix = "dynatrace-logs-backup-"
  force_destroy = true
  tags          = var.tags
}

resource "aws_s3_bucket_public_access_block" "backup" {
  count                   = local.logs_count
  region                  = var.region
  bucket                  = aws_s3_bucket.backup[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "backup" {
  count  = local.logs_count
  region = var.region
  bucket = aws_s3_bucket.backup[0].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.use_cmk ? local.kms_arn : "alias/aws/s3"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "backup" {
  count  = local.logs_count
  region = var.region
  bucket = aws_s3_bucket.backup[0].id
  rule {
    id     = "expire-failed-records"
    status = "Enabled"
    filter {}
    expiration {
      days = var.logs_backup_retention_days
    }
  }
}

# ---- Secrets Manager secret (ingest token) --------------------------------
resource "aws_secretsmanager_secret" "logs_token" {
  count                   = local.create_logs_secret ? 1 : 0
  region                  = var.region
  name_prefix             = "${var.name_prefix}-logs-ingest-token-${var.region}-"
  description             = "Dynatrace Data Acquisition logs ingest platform token"
  kms_key_id              = local.create_kms ? aws_kms_key.logs[0].arn : null
  recovery_window_in_days = 0
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "logs_token" {
  count         = local.create_logs_secret ? 1 : 0
  region        = var.region
  secret_id     = aws_secretsmanager_secret.logs_token[0].id
  secret_string = jsonencode({ api_key = var.ingest_token })
}

# ---- Firehose delivery diagnostics log group ------------------------------
resource "aws_cloudwatch_log_group" "firehose" {
  count             = local.logs_count
  region            = var.region
  name              = local.diag_lg_name
  retention_in_days = 14
  kms_key_id        = local.create_kms ? aws_kms_key.logs[0].arn : null
  tags              = var.tags
}

resource "aws_cloudwatch_log_stream" "firehose" {
  count          = local.logs_count
  region         = var.region
  name           = "delivery"
  log_group_name = aws_cloudwatch_log_group.firehose[0].name
}

# ---- Firehose delivery role (global IAM — no region) ----------------------
resource "aws_iam_role" "firehose_delivery" {
  count = local.logs_count
  name  = "${var.name_prefix}-firehose-delivery-${var.region}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "firehose.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "firehose_delivery" {
  count = local.logs_count
  name  = "delivery"
  role  = aws_iam_role.firehose_delivery[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid    = "S3Backup"
          Effect = "Allow"
          Action = [
            "s3:AbortMultipartUpload", "s3:GetBucketLocation", "s3:GetObject",
            "s3:ListBucket", "s3:ListBucketMultipartUploads", "s3:PutObject"
          ]
          Resource = [aws_s3_bucket.backup[0].arn, "${aws_s3_bucket.backup[0].arn}/*"]
        },
        {
          Sid      = "FirehoseLogging"
          Effect   = "Allow"
          Action   = "logs:PutLogEvents"
          Resource = "${aws_cloudwatch_log_group.firehose[0].arn}:*"
        },
        {
          Sid      = "SecretsManager"
          Effect   = "Allow"
          Action   = "secretsmanager:GetSecretValue"
          Resource = local.effective_logs_secret_arn
        }
      ],
      local.create_kms ? [{
        Sid      = "KMS"
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:GenerateDataKey", "kms:CreateGrant"]
        Resource = aws_kms_key.logs[0].arn
      }] : [],
      local.external_secret_uses_kms ? [{
        Sid      = "ExternalSecretKMSDecrypt"
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = var.logs_token_secret_kms_key_arn
      }] : []
    )
  })
}

# ---- Firehose delivery stream ---------------------------------------------
resource "aws_kinesis_firehose_delivery_stream" "logs" {
  count       = local.logs_count
  region      = var.region
  name        = "${var.name_prefix}-logs"
  destination = "http_endpoint"

  http_endpoint_configuration {
    url                = local.logs_endpoint
    name               = "Dynatrace delivery endpoint"
    buffering_size     = 1
    buffering_interval = 60
    role_arn           = aws_iam_role.firehose_delivery[0].arn
    s3_backup_mode     = "FailedDataOnly"
    retry_duration     = 7200

    request_configuration {
      content_encoding = "GZIP"
    }

    cloudwatch_logging_options {
      enabled         = true
      log_group_name  = aws_cloudwatch_log_group.firehose[0].name
      log_stream_name = aws_cloudwatch_log_stream.firehose[0].name
    }

    s3_configuration {
      role_arn   = aws_iam_role.firehose_delivery[0].arn
      bucket_arn = aws_s3_bucket.backup[0].arn
    }

    secrets_manager_configuration {
      enabled    = true
      secret_arn = local.effective_logs_secret_arn
      role_arn   = aws_iam_role.firehose_delivery[0].arn
    }
  }

  dynamic "server_side_encryption" {
    for_each = var.use_cmk ? [1] : []
    content {
      enabled  = true
      key_type = "CUSTOMER_MANAGED_CMK"
      key_arn  = local.kms_arn
    }
  }

  tags = var.tags

  lifecycle {
    precondition {
      condition     = var.environment_id != null
      error_message = "environment_id must be non-null when enable_logs = true (the Firehose endpoint URL is derived from it). Set dynatrace_env_url via tfvars or TF_VAR_."
    }
    precondition {
      condition     = (var.ingest_token != null) != (var.logs_token_secret_arn != null)
      error_message = "Provide exactly one of ingest_token or logs_token_secret_arn when enable_logs = true."
    }
  }
}

# ---- CloudWatch Logs -> Firehose role (global IAM — no region) ------------
resource "aws_iam_role" "cwlogs_to_firehose" {
  count = local.logs_count
  name  = "${var.name_prefix}-cwlogs-to-firehose-${var.region}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "logs.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "cwlogs_to_firehose" {
  count = local.logs_count
  name  = "put-to-firehose"
  role  = aws_iam_role.cwlogs_to_firehose[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["firehose:PutRecord", "firehose:PutRecordBatch"]
      Resource = aws_kinesis_firehose_delivery_stream.logs[0].arn
    }]
  })
}

# ---- Optional account-level subscription (auto-subscribe all log groups) ---
# Excludes the Firehose's own diagnostic log group to prevent a delivery loop.
resource "aws_cloudwatch_log_account_policy" "subscription" {
  count              = local.logs_count == 1 && var.logs_auto_subscribe ? 1 : 0
  region             = var.region
  policy_name        = "${var.name_prefix}-firehose-subscription"
  policy_type        = "SUBSCRIPTION_FILTER_POLICY"
  scope              = "ALL"
  selection_criteria = "LogGroupName NOT IN [\"${local.diag_lg_name}\"]"

  policy_document = jsonencode({
    DestinationArn = aws_kinesis_firehose_delivery_stream.logs[0].arn
    RoleArn        = aws_iam_role.cwlogs_to_firehose[0].arn
    FilterPattern  = var.logs_subscription_filter_pattern
    Distribution   = "ByLogStream"
  })

  depends_on = [aws_iam_role_policy.cwlogs_to_firehose]
}
