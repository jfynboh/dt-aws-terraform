terraform {
  required_version = ">= 1.6.0"

  required_providers {
    dynatrace = {
      # https://registry.terraform.io/providers/dynatrace-oss/dynatrace/latest
      # NOTE: dynatrace_aws_connection_role_arn must exist in the pinned version.
      # Confirm the exact minimum version during Phase 1 validation.
      source  = "dynatrace-oss/dynatrace"
      version = "~> 1.0"
    }
    aws = {
      source = "hashicorp/aws"
      # v6.0+ for enhanced region support — the ingest submodule deploys to
      # multiple regions via for_each with this single provider (no aliases).
      version = "~> 6.0"
    }
  }
}

# ---------------------------------------------------------------------------
# Dynatrace provider
#
# This module uses Settings 2.0 resources (dynatrace_aws_connection,
# dynatrace_aws_connection_role_arn, dynatrace_hub_extension_v2_config) served
# by the *classic environment API*, which uses the env URL + API token (NOT the
# DT_* platform/OAuth variables).
#
# Credentials can be supplied three ways (pick one):
#   1. terraform.tfvars:   dynatrace_env_url / dynatrace_api_token
#   2. Terraform env vars: TF_VAR_dynatrace_env_url / TF_VAR_dynatrace_api_token
#   3. Provider env vars:  DYNATRACE_ENV_URL / DYNATRACE_API_TOKEN
#                          (used automatically when the variables are left null)
#
# The env URL is the classic ".live" URL, e.g.
#   https://<environment-id>.live.dynatrace.com
#
# API token scopes (Settings > Access tokens): Read settings, Write settings,
# Read extensions, Write extensions, Read/Write extension configurations.
# A single settings-scoped API token covers all three resources.
#
# NOTE: deriving the Dynatrace environment ID (used for resource tagging and,
# later, logs/events ingest) requires the URL to be visible to Terraform, so
# prefer options 1 or 2 over option 3 if you enable push-based ingest.
# ---------------------------------------------------------------------------
provider "dynatrace" {
  # When a value is null the provider falls back to its native env var
  # (DYNATRACE_ENV_URL / DYNATRACE_API_TOKEN).
  dt_env_url   = var.dynatrace_env_url
  dt_api_token = var.dynatrace_api_token
}

# ---------------------------------------------------------------------------
# AWS provider
# Credentials are resolved from the standard AWS credential chain
# (environment variables, ~/.aws/credentials, IAM role, etc.)
# ---------------------------------------------------------------------------
provider "aws" {
  region = var.aws_region
}
