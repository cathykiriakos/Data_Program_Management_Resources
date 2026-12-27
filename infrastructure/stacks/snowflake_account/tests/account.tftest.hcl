# Runs with a mocked provider: no account, no credentials.  terraform test
mock_provider "snowflake" {}

run "account_matches_standards" {
  command = plan

  # The platform stack refers to these tags by name, so every one must exist here.
  assert {
    condition = length(setsubtract(
      [for t in module.standards.standards.required_tags : upper(t)], module.snowflake_account.tag_names
    )) == 0
    error_message = "Every required tag must be created in the account stack."
  }
  assert {
    condition     = contains(module.standards.standards.naming.platform_databases, module.standards.standards.snowflake_governance.database)
    error_message = "The governance database must be listed in naming.platform_databases."
  }
  assert {
    condition = toset(module.snowflake_account.tagger_privileges) == toset([
      "PII_TAGGERS > DATABASE > USAGE", "PII_TAGGERS > SCHEMA > USAGE", "PII_TAGGERS > TAG > APPLY",
    ])
    error_message = "The tagger role needs exactly USAGE on the database and schema, and APPLY on the tag."
  }
}
