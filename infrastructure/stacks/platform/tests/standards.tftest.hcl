# Runs with mocked providers: no accounts, no credentials.  terraform test
mock_provider "snowflake" {}
mock_provider "databricks" {}

run "dev_plans_clean" {
  command = plan
  variables { environment = "dev" }
}

run "staging_plans_clean" {
  command = plan
  variables { environment = "staging" }
}

run "prod_matches_standards" {
  command = plan
  variables { environment = "prod" }

  assert {
    condition     = contains(keys(module.standards.containers), "PROD_FINANCE_GOLD")
    error_message = "Database name must follow ENV_DOMAIN_LAYER."
  }
  assert {
    condition     = module.standards.warehouses["TRANSFORM"].name == "TRANSFORM_PROD_WH"
    error_message = "Warehouse name must follow WORKLOAD_ENV_WH."
  }
  assert {
    condition     = alltrue([for c in module.standards.containers : length(setsubtract(module.standards.standards.required_tags, keys(c.tags))) == 0])
    error_message = "Every container must carry every required tag."
  }
  assert {
    condition = length(setsubtract(flatten([
      for w in module.standards.warehouses : [for u in w.users : "${w.name}_USE > ${upper(u)}"]
    ]), module.snowflake[0].role_grants)) == 0
    error_message = "Every role listed under a warehouse's users must receive its usage role."
  }
  assert {
    condition = toset(module.snowflake[0].warehouse_usage) == toset([
      for w in module.standards.warehouses : "${w.name}_USE > ${w.name} > USAGE"
    ])
    error_message = "Each warehouse usage role must hold USAGE on its warehouse, and nothing else."
  }
  assert {
    condition = length(setsubtract(
      [for name in keys(module.standards.containers) : "PII_TAGGERS > ${name}_WRITE"], module.snowflake[0].role_grants
    )) == 0
    error_message = "Every write role must be able to set pii_type, or its columns stay unmasked."
  }
}
