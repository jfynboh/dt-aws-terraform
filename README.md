# aws-native-terraform/account — Single AWS Account Connection (no CloudFormation)

Connects a single AWS account to Dynatrace using only native Terraform resources: an IAM monitoring role registered through the Dynatrace AWS connection API, plus the da-aws monitoring configuration. 

> **Status: Phase 2 (connection + metrics + push ingest).** Metrics/topology,
> plus optional push-based **logs** (Firehose) and **events** (EventBridge)
> ingest. 

## Architecture

```
Terraform
  ├── dynatrace_aws_connection            (role ARN unset → mints object id)
  ├── aws_iam_role  (+ 2 managed policies) (ExternalId = connection object id,
  │                                          trusts Dynatrace acct 314146291599)
  ├── dynatrace_aws_connection_role_arn   (writes role ARN back to connection)
  ├── dynatrace_hub_extension_v2_config   (da-aws monitoring configuration)
  └── module.ingest_primary  (per-region, optional)
        ├── events: EventBridge connection → API destination → rule → target
        └── logs:   Firehose (http endpoint) + S3 backup + IAM roles + diag log
```

### Push-based ingest (optional)

Set `logs_ingest_enabled` / `events_ingest_enabled` and provide
`dynatrace_ingest_token`. Both reproduce the Dynatrace da-aws ingest paths
natively (endpoints derived from `dac_url`, default `da.dynatrace.com`):

- **Events** → EventBridge rule (by `event_sources`) → API destination
  `…/api/aws/eventbridge/v1/events` (auth: `Authorization: Bearer <token>` +
  `Dt-Tenant` header).
- **Logs** → Firehose `DirectPut` → `…/api/aws/firehose/v1/logs` (GZIP, 1 MiB/60s
  buffer, 7200s retry, failed-data-only S3 backup). The module creates the
  stream + roles; subscribe log groups either by setting `logs_auto_subscribe =
  true` (account-level, all groups) or by creating your own subscription filters
  using the `logs_firehose_arns` / `logs_subscription_role_arns` outputs.

**Multi-region (no provider aliases):** thanks to AWS provider v6 enhanced
region support, the ingest submodule sets `region` on each resource, and the
root deploys to every opted-in region with a single `for_each` and one AWS
provider. Just list the regions — adding one is a one-line edit:

```hcl
logs_ingest_enabled   = true
logs_ingest_regions   = ["us-east-1", "eu-central-1", "ap-southeast-2"]
events_ingest_enabled = true
events_ingest_regions = ["us-east-1", "eu-central-1"]
```

Each region gets only the capabilities it opted into; both lists default to
**`monitored_regions`** when left empty (ingest follows what you monitor). Narrow
them explicitly if needed — e.g. set `events_ingest_regions` when `monitored_regions`
includes a region that doesn't support EventBridge API destinations. No
`provider "aws"` aliases are needed.

The connection↔role dependency is a clean linear chain (connection → role →
role-ARN), so it applies in a single `terraform apply` with no cycle. This is
the provider's intended two-resource pattern for the
`builtin:hyperscaler-authentication.connections.aws` schema.

## Prerequisites

- Terraform ≥ 1.6.0
- AWS provider **≥ 6.0** (enhanced region support — required for the single-provider
  multi-region ingest) with credentials for the target account
- Dynatrace provider with `dynatrace_aws_connection` **and**
  `dynatrace_aws_connection_role_arn` (pin the version during validation)
- da-aws extension enabled in your Dynatrace environment
- A Dynatrace **API token** (`dt0c01...`) with scopes: Read settings, Write
  settings, Read extensions, Write extensions, Read/Write extension
  configurations. All resources here are Settings 2.0 objects served by the
  **classic environment API**, so the provider uses `DYNATRACE_ENV_URL`
  (the `.live` URL) + `DYNATRACE_API_TOKEN` — **not** the `DT_*` platform/OAuth
  variables.

## Usage

```bash
cd aws-native-terraform/account
cp terraform.tfvars.example terraform.tfvars   # edit values

# Dynatrace auth — choose ONE of:
#   (a) set dynatrace_env_url / dynatrace_api_token in terraform.tfvars
#   (b) export TF_VAR_dynatrace_env_url / TF_VAR_dynatrace_api_token
#   (c) export the provider's native env vars (leave the variables null):
export DYNATRACE_ENV_URL="https://<env-id>.live.dynatrace.com"   # note: .live
export DYNATRACE_API_TOKEN="dt0c01...."                          # settings + extensions scopes

# AWS auth via the standard credential chain (profile, env vars, or role)

terraform init
terraform validate
terraform plan
terraform apply
```

## Phase 1 validation checklist

1. `terraform plan` shows a linear dependency, **no cycle**, and no
   `aws_cloudformation_*` resources.
2. A single `terraform apply` succeeds. If `dynatrace_aws_connection_role_arn`
   fails with an `sts:AssumeRole`/web-identity error, that is AWS IAM eventual
   consistency — the resource retries for 2 minutes; re-apply if needed.
3. In Dynatrace, **Settings > Accounts** (or Cloud > AWS) shows the connection
   as **Healthy**, and the monitoring configuration is active.
4. Confirm `dynatrace_aws_connection.this.id` is the value used both as the IAM
   role `ExternalId` and as the monitoring config `connectionId` (outputs).

### Push-ingest validation (when enabled)

- **Events:** with `events_ingest_enabled = true`, send a matching test event to
  the bus (e.g. `aws events put-events` with a `source` in `event_sources`) and
  confirm it lands in Dynatrace: `fetch events | filter dt.da.source ==
  "aws-event-ingest"`. Check the EventBridge rule has a healthy target.
- **Logs:** with `logs_ingest_enabled = true`, subscribe a log group (set
  `logs_auto_subscribe = true`, or create a subscription filter using the
  per-region `logs_firehose_arns` + `logs_subscription_role_arns` outputs), generate log
  activity, and confirm logs appear in Dynatrace (attribute
  `aws.data_firehose.arn`). The Firehose **FailedDataOnly** S3 backup bucket
  should stay empty — objects there indicate delivery failures (check the
  Firehose `HTTP endpoint delivery` metrics and the diagnostic log group).

## Inputs (Phase 1)

| Name | Required | Default | Description |
|------|----------|---------|-------------|
| `dynatrace_env_url` | no¹ | `null` | Classic `.live` Dynatrace URL; null → `DYNATRACE_ENV_URL` env var |
| `dynatrace_api_token` | no¹ | `null` | API token (sensitive); null → `DYNATRACE_API_TOKEN` env var |
| `connection_name` | yes | – | Connection name (letters/numbers/hyphens, starts with a letter) |
| `aws_account_id` | yes | – | 12-digit AWS account ID |
| `monitored_regions` | yes | – | Regions to monitor (must include `us-east-1`) |
| `aws_region` | no | `us-east-1` | Provider / deployment region |
| `monitoring_role_name` | no | `DynatraceMonitoringRole` | IAM role + policy name prefix |
| `monitoring_role_path` | no | `/` | IAM path for the role and policies |
| `monitoring_role_max_session_duration` | no | `3600` | Role max session seconds (3600–43200) |
| `permissions_boundary_arn` | no | `null` | Optional IAM permissions boundary |
| `dynatrace_aws_account_id` | no | `314146291599` | Dynatrace account that assumes the role |
| `monitoring_config_scope` | no | `integration-aws` | da-aws monitoring config scope |
| `feature_sets` | no | 23 core services | da-aws feature sets |
| `tags` | no | `{}` | Tags for AWS resources |
| `dynatrace_ingest_token` | no² | `null` | Ingest token (sensitive); required when logs/events enabled |
| `logs_ingest_enabled` | no | `false` | Deploy Firehose logs ingest |
| `events_ingest_enabled` | no | `false` | Deploy EventBridge events ingest |
| `logs_ingest_regions` / `events_ingest_regions` | no | `monitored_regions` | Regions to deploy ingest into; defaults to all monitored regions |
| `event_sources` | no | `["aws.health"]` | EventBridge sources to forward |
| `event_bus_name` | no | `default` | EventBridge bus to consume from |
| `logs_auto_subscribe` | no | `false` | Account-level subscription of all log groups to the Firehose |
| `logs_subscription_filter_pattern` | no | `""` | Filter for the auto-subscription (empty = all) |
| `dac_url` | no | `da.dynatrace.com` | Dynatrace Data Acquisition host for ingest endpoints |
| `use_cmk` / `kms_key_arn` | no | `false` / `null` | Customer-managed KMS for the logs stream/secret/bucket |

¹ The credentials are individually optional, but you must supply each one through
exactly one channel: `terraform.tfvars`, `TF_VAR_*`, or the provider's native
`DYNATRACE_*` env var. If you enable push-based ingest, provide the URL via
tfvars or `TF_VAR_` (not the provider env var) so the environment ID is derivable.

² `dynatrace_ingest_token` is required only when `logs_ingest_enabled` or
`events_ingest_enabled` is true (a plan precondition enforces this). Supply it
via tfvars or `TF_VAR_dynatrace_ingest_token`; keep it out of source control.

## Operational notes

- **Updating the monitoring configuration (day-2):** the `dynatrace_hub_extension_v2_config`
  resource uses `ignore_changes = [value]` to avoid perpetual diffs from
  Dynatrace's server-side normalization. As a result, later changes to
  `feature_sets`, `monitored_regions`, or the logs/events toggles are **not**
  pushed by a normal `apply`. Force replacement to push a config change:
  `terraform apply -replace=dynatrace_hub_extension_v2_config.aws_connection`
  (the connection and IAM role are untouched, so monitoring continues).
- **Multiple connections in one account:** the monitoring IAM role and its two
  policies use fixed names (`monitoring_role_name`, default `DynatraceMonitoringRole`).
  To run a second connection in the same AWS account, override
  `monitoring_role_name` so the global IAM names don't collide.
- **`logs_auto_subscribe`:** an account-level subscription filter policy is
  single-per-type per region. Enabling it in one region per account is fine;
  don't enable two separate deployments' auto-subscribe in the same region.

## Outputs

| Name | Description |
|------|-------------|
| `connection_id` | Dynatrace AWS connection object ID (= IAM role ExternalId) |
| `monitoring_role_arn` | ARN of the Dynatrace monitoring IAM role |
| `monitoring_config_id` | da-aws monitoring configuration ID |
| `monitoring_role_name` | Name of the Dynatrace monitoring IAM role |
| `external_id` | ExternalId enforced by the role trust policy (= connection ID) |
| `logs_firehose_arns` | Map of region → Firehose stream ARN (subscription-filter destination) |
| `logs_subscription_role_arns` | Map of region → role ARN for subscription filters |
| `logs_backup_buckets` | Map of region → Firehose failed-data S3 backup bucket |
| `events_rule_arns` | Map of region → EventBridge rule ARN |
