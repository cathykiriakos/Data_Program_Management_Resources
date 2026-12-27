# Each fixture breaks one rule. No providers are involved.  terraform test
variables {
  standards_file = "../../standards/data_standards.yaml"
}

run "accepts_valid_config" {
  command = plan
  variables { config_file = "../../config/dev.yaml" }
}

run "rejects_bad_domain" {
  command = plan
  variables { config_file = "tests/fixtures/bad_domain/dev.yaml" }
  expect_failures = [output.standards]
}

run "rejects_bad_classification" {
  command = plan
  variables { config_file = "tests/fixtures/bad_classification/dev.yaml" }
  expect_failures = [output.standards]
}

run "rejects_oversized_warehouse" {
  command = plan
  variables { config_file = "tests/fixtures/oversized_warehouse/dev.yaml" }
  expect_failures = [output.standards]
}

run "rejects_public_reader" {
  command = plan
  variables { config_file = "tests/fixtures/public_reader/dev.yaml" }
  expect_failures = [output.standards]
}

run "rejects_warehouse_nobody_can_use" {
  command = plan
  variables { config_file = "tests/fixtures/idle_warehouse/dev.yaml" }
  expect_failures = [output.standards]
}
