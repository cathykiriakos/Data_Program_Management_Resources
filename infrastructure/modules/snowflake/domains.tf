# One database per domain and layer, with schemas, access roles and tags.
# Needs the shared tags and roles from stacks/snowflake_account to exist first.
locals {
  gov = var.standards.snowflake_governance

  # Built from names, so the values are known at plan time and tools/plan_policy.py can
  # prove tag coverage before anything is applied.
  tag_ids = {
    for t in var.standards.required_tags : t => format("\"%s\".\"%s\".\"%s\"", local.gov.database, local.gov.tag_schema, upper(t))
  }

  schemas = merge([
    for key, c in var.containers : {
      for schema, description in c.schemas : "${key}.${upper(schema)}" => {
        container   = key
        name        = upper(schema)
        description = description
      }
    }
  ]...)

  # Access roles hold privileges. Functional roles (readers, writers) only ever receive access roles.
  role_members = merge([
    for key, c in var.containers : merge(
      { for r in c.readers : "${key}_READ|${upper(r)}" => { access_role = "${key}_READ", member = upper(r) } },
      { for w in c.writers : "${key}_WRITE|${upper(w)}" => { access_role = "${key}_WRITE", member = upper(w) } },
    )
  ]...)

  access_roles = merge([
    for key in keys(var.containers) : {
      "${key}_READ"  = { container = key, schema_privileges = ["USAGE"] }
      "${key}_WRITE" = { container = key, schema_privileges = ["USAGE", "CREATE TABLE", "CREATE VIEW"] }
    }
  ]...)

  read_objects = merge([
    for role, r in local.access_roles : {
      for t in ["TABLES", "VIEWS"] : "${role}|${t}" => { role = role, container = r.container, type = t }
    }
  ]...)

  database_tags = merge([
    for key, c in var.containers : {
      for tag, value in c.tags : "${key}|${tag}" => { container = key, tag = tag, value = value }
    }
  ]...)
}

resource "snowflake_database" "this" {
  for_each = var.containers

  name                        = each.value.name
  comment                     = each.value.description
  data_retention_time_in_days = var.standards.retention_days[var.environment]

  lifecycle { prevent_destroy = true }
}

resource "snowflake_schema" "this" {
  for_each = local.schemas

  database            = snowflake_database.this[each.value.container].name
  name                = each.value.name
  comment             = each.value.description
  with_managed_access = "true" # object owners cannot hand out grants

  lifecycle { prevent_destroy = true }
}

resource "snowflake_tag_association" "database" {
  for_each = local.database_tags

  object_identifiers = [format("\"%s\"", snowflake_database.this[each.value.container].name)]
  object_type        = "DATABASE"
  tag_id             = local.tag_ids[each.value.tag]
  tag_value          = each.value.value
}

resource "snowflake_account_role" "access" {
  for_each = local.access_roles

  name    = each.key
  comment = "Access role for ${each.value.container}. Grant to roles, never to users."
}

resource "snowflake_grant_privileges_to_account_role" "database_usage" {
  for_each = local.access_roles

  account_role_name = snowflake_account_role.access[each.key].name
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.this[each.value.container].name
  }
}

resource "snowflake_grant_privileges_to_account_role" "schemas" {
  for_each = {
    for key, s in merge([
      for role, r in local.access_roles : {
        for sk, s in local.schemas : "${role}|${sk}" => { role = role, schema = sk, privileges = r.schema_privileges }
        if s.container == r.container
      }
    ]...) : key => s
  }

  account_role_name = snowflake_account_role.access[each.value.role].name
  privileges        = each.value.privileges

  on_schema {
    schema_name = snowflake_schema.this[each.value.schema].fully_qualified_name
  }
}

# Tables and views are created later by dbt, so read access is a future grant.
resource "snowflake_grant_privileges_to_account_role" "future_select" {
  for_each = local.read_objects

  account_role_name = snowflake_account_role.access[each.value.role].name
  privileges        = ["SELECT"]

  on_schema_object {
    future {
      object_type_plural = each.value.type
      in_database        = snowflake_database.this[each.value.container].name
    }
  }
}

resource "snowflake_grant_account_role" "members" {
  for_each = local.role_members

  role_name        = snowflake_account_role.access[each.value.access_role].name
  parent_role_name = each.value.member # functional role, provisioned by the identity team
}

# Lets pipelines set pii_type on the columns they create, which is what triggers masking.
resource "snowflake_grant_account_role" "tagger" {
  for_each = { for role, r in local.access_roles : role => r if endswith(role, "_WRITE") }

  role_name        = local.gov.tagger_role
  parent_role_name = snowflake_account_role.access[each.key].name
}
