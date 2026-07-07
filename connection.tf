# ===========================================================================
# Dynatrace AWS connection + IAM monitoring role (native, no CloudFormation)
#
# Reproduces the "Create AWS connection via API" flow:
# https://docs.dynatrace.com/docs/ingest-from/amazon-web-services/
#   create-an-aws-connection/aws-connection-api
#
# The connection↔role dependency is resolved with the provider's two-resource
# split (no cycle, single apply):
#
#   dynatrace_aws_connection (role ARN unset)         -> mints object id
#        -> aws_iam_role (ExternalId = connection id)  -> role ARN
#             -> dynatrace_aws_connection_role_arn      -> writes ARN back
# ===========================================================================

# STEP 1 — Create the AWS connection (role ARN intentionally not set yet).
# role_based_auth with the SVC:com.dynatrace.da consumer is the data-acquisition
# (da-aws) monitoring connection — NOT the web_identity/OIDC workflow connector.
resource "dynatrace_aws_connection" "this" {
  name = var.connection_name

  role_based_auth {
    consumers = ["SVC:com.dynatrace.da"]
  }
}

# STEP 2 — IAM managed policies (verbatim from the Dynatrace API guide).
resource "aws_iam_policy" "dynatrace_monitoring" {
  name        = "${var.monitoring_role_name}Policy"
  path        = var.monitoring_role_path
  description = "Dynatrace monitoring — topology inventory + CloudWatch read"
  policy      = file("${path.module}/policies/dynatrace-monitoring-policy.json")
  tags        = var.tags
}

resource "aws_iam_policy" "dynatrace_monitoring_2" {
  name        = "${var.monitoring_role_name}Policy-2"
  path        = var.monitoring_role_path
  description = "Dynatrace monitoring — additional topology inventory"
  policy      = file("${path.module}/policies/dynatrace-monitoring-policy-2.json")
  tags        = var.tags
}

# STEP 2 (cont.) — Cross-account monitoring role.
# Trusts the Dynatrace AWS account (314146291599) and requires the connection's
# object id as the ExternalId, exactly as the API guide specifies.
resource "aws_iam_role" "dynatrace_monitoring" {
  name                 = var.monitoring_role_name
  path                 = var.monitoring_role_path
  max_session_duration = var.monitoring_role_max_session_duration
  permissions_boundary = var.permissions_boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${var.dynatrace_aws_account_id}:root" }
        Action    = "sts:AssumeRole"
        Condition = {
          StringEquals = {
            "sts:ExternalId" = dynatrace_aws_connection.this.id
          }
        }
      }
    ]
  })

  tags = merge(var.tags, local.env_id_tag)
}

resource "aws_iam_role_policy_attachment" "dynatrace_monitoring" {
  role       = aws_iam_role.dynatrace_monitoring.name
  policy_arn = aws_iam_policy.dynatrace_monitoring.arn
}

resource "aws_iam_role_policy_attachment" "dynatrace_monitoring_2" {
  role       = aws_iam_role.dynatrace_monitoring.name
  policy_arn = aws_iam_policy.dynatrace_monitoring_2.arn
}

# STEP 3 — Write the role ARN back onto the connection.
# Separate resource => no cycle. The provider retries for up to 2 minutes to
# absorb IAM eventual consistency when the role is created in the same apply.
resource "dynatrace_aws_connection_role_arn" "this" {
  aws_connection_id = dynatrace_aws_connection.this.id
  role_arn          = aws_iam_role.dynatrace_monitoring.arn

  timeouts {
    create = "2m"
  }
}
