# Variable-validation tests. Validations run before any provider interaction,
# so these need no real credentials. Mock providers keep `command = plan` happy.
#
# Run from the module root:  terraform test

mock_provider "aws" {}
mock_provider "dynatrace" {}

# Baseline valid inputs shared by all runs (individual runs override to break one rule).
# NOTE: terraform test auto-loads terraform.tfvars, so we pin every consequential
# variable here to keep the suite hermetic regardless of the operator's tfvars.
variables {
  connection_name        = "TestConn"
  aws_account_id         = "123456789012"
  monitored_regions      = ["us-east-1"]
  dynatrace_env_url      = "https://abc12345.live.dynatrace.com"
  logs_ingest_enabled    = false
  events_ingest_enabled  = false
  dynatrace_ingest_token = null
}

run "rejects_invalid_env_url" {
  command   = plan
  variables { dynatrace_env_url = "http://example.com" }
  expect_failures = [var.dynatrace_env_url]
}

run "accepts_null_env_url" {
  # null is allowed (provider falls back to DYNATRACE_ENV_URL); no failure expected.
  command   = plan
  variables { dynatrace_env_url = null }
}

run "requires_us_east_1_in_monitored_regions" {
  command   = plan
  variables { monitored_regions = ["eu-central-1"] }
  expect_failures = [var.monitored_regions]
}

run "rejects_malformed_aws_account_id" {
  command   = plan
  variables { aws_account_id = "12345" }
  expect_failures = [var.aws_account_id]
}

run "rejects_connection_name_with_space" {
  command   = plan
  variables { connection_name = "bad name" }
  expect_failures = [var.connection_name]
}

# ca-west-1 is valid for LOGS but NOT for EVENTS — exercises the smaller events allow-list.
run "rejects_events_region_unsupported" {
  command   = plan
  variables { events_ingest_regions = ["ca-west-1"] }
  expect_failures = [var.events_ingest_regions]
}

run "accepts_ca_west_1_for_logs" {
  command   = plan
  variables { logs_ingest_regions = ["ca-west-1"] }
}

run "rejects_logs_region_unsupported" {
  command   = plan
  variables { logs_ingest_regions = ["xx-fake-1"] }
  expect_failures = [var.logs_ingest_regions]
}

run "rejects_role_path_without_slashes" {
  command   = plan
  variables { monitoring_role_path = "noslashes" }
  expect_failures = [var.monitoring_role_path]
}

run "rejects_session_duration_below_minimum" {
  command   = plan
  variables { monitoring_role_max_session_duration = 100 }
  expect_failures = [var.monitoring_role_max_session_duration]
}

# ===========================================================================
# Tag enrichment & filtering validation tests
# ===========================================================================

run "accepts_empty_tag_enrichment_keys" {
  command   = plan
  variables { tag_enrichment_keys = [] }
}

run "rejects_too_many_tag_enrichment_keys" {
  command   = plan
  variables {
    tag_enrichment_keys = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p", "q", "r", "s", "t", "u"]
  }
  expect_failures = [var.tag_enrichment_keys]
}

run "accepts_20_tag_enrichment_keys" {
  command   = plan
  variables {
    tag_enrichment_keys = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p", "q", "r", "s", "t"]
  }
}

run "accepts_empty_tag_filtering_rules" {
  command   = plan
  variables { tag_filtering_rules = [] }
}

run "rejects_too_many_tag_filtering_rules" {
  command   = plan
  variables {
    tag_filtering_rules = [
      { key = "a", value = "b", condition = "INCLUDE" },
      { key = "c", value = "d", condition = "INCLUDE" },
      { key = "e", value = "f", condition = "INCLUDE" },
      { key = "g", value = "h", condition = "INCLUDE" },
      { key = "i", value = "j", condition = "INCLUDE" },
      { key = "k", value = "l", condition = "INCLUDE" },
      { key = "m", value = "n", condition = "INCLUDE" },
      { key = "o", value = "p", condition = "INCLUDE" },
      { key = "q", value = "r", condition = "INCLUDE" },
      { key = "s", value = "t", condition = "INCLUDE" },
      { key = "u", value = "v", condition = "INCLUDE" },
    ]
  }
  expect_failures = [var.tag_filtering_rules]
}

run "rejects_invalid_tag_filtering_condition" {
  command   = plan
  variables {
    tag_filtering_rules = [{ key = "Environment", value = "production", condition = "BOTH" }]
  }
  expect_failures = [var.tag_filtering_rules]
}

run "accepts_valid_tag_filtering_rules" {
  command   = plan
  variables {
    tag_filtering_rules = [
      { key = "Environment", value = "production", condition = "INCLUDE" },
      { key = "Team", value = "platform", condition = "EXCLUDE" },
    ]
  }
}

run "rejects_dt_attributes_with_both_tag_key_and_literal" {
  command   = plan
  variables {
    dt_attributes_enrichment = {
      "dt.test" = { tag_key = "TestTag", literal = "fixed-value" }
    }
  }
  expect_failures = [var.dt_attributes_enrichment]
}

run "rejects_dt_attributes_with_neither_tag_key_nor_literal" {
  command   = plan
  variables {
    dt_attributes_enrichment = {
      "dt.test" = {}
    }
  }
  expect_failures = [var.dt_attributes_enrichment]
}

run "accepts_dt_attributes_with_tag_key_only" {
  command   = plan
  variables {
    dt_attributes_enrichment = {
      "dt.security_context" = { tag_key = "SecurityContext" }
    }
  }
}

run "accepts_dt_attributes_with_literal_only" {
  command   = plan
  variables {
    dt_attributes_enrichment = {
      "dt.env.type" = { literal = "production" }
    }
  }
}

run "accepts_mixed_dt_attributes_entries" {
  command   = plan
  variables {
    dt_attributes_enrichment = {
      "dt.security_context" = { tag_key = "SecurityContext" },
      "dt.cost.costcenter"  = { tag_key = "CostCenter" },
      "dt.env.type"         = { literal = "production" }
    }
  }
}
