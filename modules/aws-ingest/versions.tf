terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source = "hashicorp/aws"
      # v6.0+ required for enhanced region support (per-resource `region` arg),
      # which lets the root deploy this module to many regions via for_each with
      # a single provider — no provider aliases.
      version = ">= 6.0"
    }
  }
}
