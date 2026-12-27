# Tag vocabulary and tag-based masking. Everything here is per Snowflake account.
locals {
  pii_role = upper(var.standards.masking.reader_group)

  # pii_type carries the masking policies, so it is declared separately.
  plain_tags = setsubtract(distinct(concat(var.standards.required_tags, keys(var.governed_tags))), ["pii_type"])

  # Built from names, not fully_qualified_name, so the values are known at plan time
  # and tools/plan_policy.py can prove tag coverage before anything is applied.
  tag_ids = {
    for k, t in snowflake_tag.standard : k => format("\"%s\".\"%s\".\"%s\"", t.database, t.schema, t.name)
  }
}

resource "snowflake_database" "governance" {
  name                        = "GOVERNANCE"
  comment                     = "Shared tags and policies. Managed by Terraform."
  data_retention_time_in_days = var.standards.retention_days[var.environment]

  lifecycle { prevent_destroy = true }
}

resource "snowflake_schema" "governance" {
  for_each = {
    TAGS     = "Governed tag vocabulary"
    POLICIES = "Masking and row access policies"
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
  schema           = snowflake_schema.governance["POLICIES"].name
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
  schema                 = snowflake_schema.governance["TAGS"].name
  name                   = upper(each.key)
  comment                = "Standard tag ${each.key}"
  ordered_allowed_values = lookup(var.governed_tags, each.key, null)
}

# Any column that carries this tag is masked, whoever created the table.
resource "snowflake_tag" "pii_type" {
  database               = snowflake_database.governance.name
  schema                 = snowflake_schema.governance["TAGS"].name
  name                   = "PII_TYPE"
  comment                = "PII category. Column level only. Triggers masking."
  ordered_allowed_values = var.governed_tags["pii_type"]
  masking_policies       = [for p in snowflake_masking_policy.pii : p.fully_qualified_name]
}
