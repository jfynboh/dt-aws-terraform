# Tests — `aws-native-terraform/account`

Native Terraform tests (`terraform test`, Terraform ≥ 1.6). They use
`mock_provider` so the **plan-level** suites need **no real AWS or Dynatrace
credentials** and create nothing.

## Run

```bash
cd aws-native-terraform/account
terraform init        # one-time: downloads the aws + dynatrace provider plugins
terraform test        # runs every tests/*.tftest.hcl
terraform test -verbose
terraform test -filter=tests/variable_validation.tftest.hcl   # a single file
```

> `terraform init` still needs network once to fetch provider plugins (mocking
> replaces the API calls, not the plugin schema). After that, tests run offline.

## What's covered

| File | Focus |
|------|-------|
| `variable_validation.tftest.hcl` | Input validations: env-URL format, `monitored_regions` must include `us-east-1`, account-ID/name patterns, IAM role path/session bounds, and the **logs vs. events region allow-lists** (e.g. `ca-west-1` is valid for logs but rejected for events). |
| `preconditions.tftest.hcl` | Ingest requires `dynatrace_ingest_token`; happy path with token + URL produces ingest outputs. |
| `defaults.tftest.hcl` | Core resources present (role name, trust policy references `314146291599`, config scope); ingest outputs are `null` when disabled; role/policy name overrides. |
| `ingest_submodule.tftest.hcl` | `aws-ingest` submodule in isolation: exact events/logs endpoint URLs from `environment_id` + `dac_url`, `retry_duration = 7200`, retry attempts `185`, region-suffixed IAM names, `count = 0` when disabled, and the `environment_id` precondition. |

## Notes

- These are **plan-level** unit tests. They assert configuration logic, not live
  behavior. End-to-end data flow (events landing in Dynatrace, logs via Firehose)
  still needs a real `apply` against a test environment — see the module README.
- If a `terraform` version or provider-schema difference makes an assertion's
  attribute path or `expect_failures` target need adjusting, tweak it and re-run;
  the assertions are written against AWS provider v5 / Terraform 1.6 conventions.
