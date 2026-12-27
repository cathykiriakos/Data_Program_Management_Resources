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
}
