# Unity Catalog mirror of the Snowflake module: catalogs, schemas, grants, tags, ABAC masks.
locals {
  catalogs = { for key, c in var.containers : lower(key) => c }

  schemas = merge([
    for catalog, c in local.catalogs : {
      for schema, description in c.schemas : "${catalog}.${schema}" => {
        catalog     = catalog
        name        = schema
        description = description
      }
    }
  ]...)

  catalog_tags = merge([
    for catalog, c in local.catalogs : {
      for tag, value in c.tags : "${catalog}|${tag}" => { catalog = catalog, tag = tag, value = value }
    }
  ]...)

  masks = merge([
    for catalog in keys(local.catalogs) : {
      for fn, types in var.standards.masking.databricks : "${catalog}|${fn}" => {
        catalog   = catalog
        function  = fn
        condition = join(" OR ", [for t in types : "has_tag_value('pii_type', '${t}')"])
      }
    }
  ]...)

  cluster = var.standards.cluster_policy
}

resource "databricks_catalog" "this" {
  for_each = local.catalogs

  name           = each.key
  comment        = each.value.description
  storage_root   = var.catalog_storage_root
  isolation_mode = "ISOLATED" # visible only to workspaces it is bound to

  lifecycle { prevent_destroy = true }
}

resource "databricks_schema" "this" {
  for_each = local.schemas

  catalog_name = databricks_catalog.this[each.value.catalog].name
  name         = each.value.name
  comment      = each.value.description

  lifecycle { prevent_destroy = true }
}

resource "databricks_entity_tag_assignment" "catalog" {
  for_each = local.catalog_tags

  entity_type = "catalogs"
  entity_name = databricks_catalog.this[each.value.catalog].name
  tag_key     = each.value.tag
  tag_value   = each.value.value
}

# Authoritative: a grant added by hand on a catalog shows up as drift and is removed on apply.
resource "databricks_grants" "catalog" {
  for_each = local.catalogs

  catalog = databricks_catalog.this[each.key].name

  dynamic "grant" {
    for_each = toset(each.value.readers)
    content {
      principal  = grant.value
      privileges = ["BROWSE", "USE_CATALOG", "USE_SCHEMA", "SELECT"]
    }
  }

  dynamic "grant" {
    for_each = toset(each.value.writers)
    content {
      principal  = grant.value
      privileges = ["BROWSE", "USE_CATALOG", "USE_SCHEMA", "SELECT", "MODIFY", "CREATE_TABLE"]
    }
  }
}

# ABAC: one policy per catalog and mask function. New tables are covered as soon as columns are tagged.
resource "databricks_policy_info" "pii_mask" {
  for_each = local.masks

  name                  = "pii_${each.value.function}"
  comment               = "Masks columns tagged pii_type for everyone outside ${var.standards.masking.reader_group}"
  on_securable_type     = "CATALOG"
  on_securable_fullname = databricks_catalog.this[each.value.catalog].name
  for_securable_type    = "TABLE"
  policy_type           = "POLICY_TYPE_COLUMN_MASK"
  to_principals         = ["account users"]
  except_principals     = [var.standards.masking.reader_group]

  match_columns = [{
    condition = each.value.condition
    alias     = "pii_col"
  }]

  column_mask = {
    function_name = "${var.mask_function_schema}.${each.value.function}"
    on_column     = "pii_col"
  }
}

resource "databricks_cluster_policy" "standard" {
  name        = "standard-${var.environment}"
  description = "Default compute policy. Values come from data_standards.yaml."

  definition = jsonencode({
    spark_version = {
      type         = "allowlist"
      values       = local.cluster.spark_versions
      defaultValue = local.cluster.spark_versions[0]
    }
    autotermination_minutes = {
      type         = "range"
      minValue     = 10
      maxValue     = local.cluster.max_autotermination_minutes
      defaultValue = local.cluster.default_autotermination_minutes
    }
    "autoscale.max_workers" = {
      type     = "range"
      maxValue = local.cluster.max_workers[var.environment]
    }
    "custom_tags.environment" = { type = "fixed", value = var.environment }
    "custom_tags.managed_by"  = { type = "fixed", value = "terraform" }
    "custom_tags.owner"       = { type = "unlimited", isOptional = false }
    "custom_tags.cost_center" = { type = "unlimited", isOptional = false }
    "custom_tags.project"     = { type = "unlimited", isOptional = false }
    "custom_tags.domain"      = { type = "unlimited", isOptional = false }
  })
}
