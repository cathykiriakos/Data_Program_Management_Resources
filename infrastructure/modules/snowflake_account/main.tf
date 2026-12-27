# Tag vocabulary and tag-based masking. One copy per Snowflake account, however many
# environments share it, so it has its own state (stacks/snowflake_account).
locals {
  gov      = var.standards.snowflake_governance
  pii_role = upper(var.standards.masking.reader_group)

  # pii_type carries the masking policies, so it is declared separately.
  plain_tags = setsubtract(distinct(concat(var.standards.required_tags, keys(var.governed_tags))), ["pii_type"])
}

resource "snowflake_database" "governance" {
  name                        = local.gov.database
  comment                     = "Shared tags and policies. Managed by Terraform."
  data_retention_time_in_days = local.gov.retention_days

  lifecycle { prevent_destroy = true }
}

resource "snowflake_schema" "governance" {
  for_each = {
    (local.gov.tag_schema)    = "Governed tag vocabulary"
    (local.gov.policy_schema) = "Masking and row access policies"
  }

  database            = snowflake_database.governance.name
  name                = each.key
  comment             = each.value
  with_managed_access = "true"

  lifecycle { prevent_destroy = true }
}

resource "snowflake_account_role" "pii_reader" {
  name    = local.pii_role
  comment = "Sees PII in clear text. Membership is reviewed quarterly."
}

resource "snowflake_masking_policy" "pii" {
  for_each = var.standards.masking.snowflake

  database         = snowflake_database.governance.name
  schema           = snowflake_schema.governance[local.gov.policy_schema].name
  name             = "MASK_PII_${each.key}"
  comment          = "Masks ${each.key} columns tagged pii_type"
  return_data_type = each.key

  argument {
    name = "VAL"
    type = each.key
  }

  body = "CASE WHEN IS_ROLE_IN_SESSION('${local.pii_role}') THEN VAL ELSE ${each.value} END"
}

resource "snowflake_tag" "standard" {
  for_each = local.plain_tags

  database               = snowflake_database.governance.name
  schema                 = snowflake_schema.governance[local.gov.tag_schema].name
  name                   = upper(each.key)
  comment                = "Standard tag ${each.key}"
  ordered_allowed_values = lookup(var.governed_tags, each.key, null)
}

# Any column that carries this tag is masked, whoever created the table.
resource "snowflake_tag" "pii_type" {
  database               = snowflake_database.governance.name
  schema                 = snowflake_schema.governance[local.gov.tag_schema].name
  name                   = "PII_TYPE"
  comment                = "PII category. Column level only. Triggers masking."
  ordered_allowed_values = var.governed_tags["pii_type"]
  masking_policies       = [for p in snowflake_masking_policy.pii : p.fully_qualified_name]
}

# Setting a tag needs APPLY on the tag as well as ownership of the table. The platform
# stack grants this role to every write role, so dbt can tag the columns it creates.
resource "snowflake_account_role" "pii_tagger" {
  name    = local.gov.tagger_role
  comment = "May set PII_TYPE on objects it owns. Does not unmask anything."
}

resource "snowflake_grant_privileges_to_account_role" "tagger_database" {
  account_role_name = snowflake_account_role.pii_tagger.name
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.governance.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "tagger_schema" {
  account_role_name = snowflake_account_role.pii_tagger.name
  privileges        = ["USAGE"]

  on_schema {
    schema_name = snowflake_schema.governance[local.gov.tag_schema].fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "tagger_apply" {
  account_role_name = snowflake_account_role.pii_tagger.name
  privileges        = ["APPLY"]

  on_schema_object {
    object_type = "TAG"
    object_name = snowflake_tag.pii_type.fully_qualified_name
  }
}
