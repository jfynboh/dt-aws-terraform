# ===========================================================================
# Push-based ingest wiring (multi-region via a single provider)
#
# Using AWS provider v6 enhanced region support, the aws-ingest submodule sets
# `region` on each regional resource. So we deploy to every opted-in region with
# one `for_each` over a region set and the root's single aws provider — no
# provider aliases, no per-region copy/paste.
#
# Each region instance enables only the capabilities that region opted into:
#   - logs   when the region is in local.effective_logs_regions
#   - events when the region is in local.effective_events_regions
# ===========================================================================

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

module "ingest" {
  for_each = local.ingest_regions
  source   = "./modules/aws-ingest"

  region         = each.value
  account_id     = data.aws_caller_identity.current.account_id
  partition      = data.aws_partition.current.partition
  name_prefix    = lower(var.connection_name)
  environment_id = local.environment_id
  dac_url        = var.dac_url
  ingest_token   = var.dynatrace_ingest_token
  tags           = var.tags

  enable_events  = contains(local.effective_events_regions, each.value)
  event_sources  = var.event_sources
  event_bus_name = var.event_bus_name

  enable_logs                      = contains(local.effective_logs_regions, each.value)
  logs_auto_subscribe              = var.logs_auto_subscribe
  logs_subscription_filter_pattern = var.logs_subscription_filter_pattern

  use_cmk     = var.use_cmk
  kms_key_arn = var.kms_key_arn
}
