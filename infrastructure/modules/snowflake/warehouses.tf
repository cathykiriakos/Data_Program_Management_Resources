locals {
  warehouse_users = merge([
    for key, w in var.warehouses : {
      for u in w.users : "${key}|${upper(u)}" => { warehouse = key, member = upper(u) }
    }
  ]...)

  warehouse_tags = merge([
    for key, w in var.warehouses : {
      for tag, value in w.tags : "${key}|${tag}" => { warehouse = key, tag = tag, value = value }
    }
  ]...)
}

resource "snowflake_resource_monitor" "this" {
  for_each = var.warehouses

  name            = "${each.value.name}_MONITOR"
  credit_quota    = each.value.monthly_credits
  frequency       = "MONTHLY"
  start_timestamp = "IMMEDIATELY"
  notify_triggers = var.standards.warehouse.notify_percent
  suspend_trigger = var.standards.warehouse.suspend_percent
}

resource "snowflake_warehouse" "this" {
  for_each = var.warehouses

  name                = each.value.name
  comment             = each.value.description
  warehouse_size      = each.value.size
  auto_suspend        = each.value.auto_suspend
  auto_resume         = "true"
  initially_suspended = true
  resource_monitor    = snowflake_resource_monitor.this[each.key].fully_qualified_name
}

resource "snowflake_tag_association" "warehouse" {
  for_each = local.warehouse_tags

  object_identifiers = [format("\"%s\"", snowflake_warehouse.this[each.value.warehouse].name)]
  object_type        = "WAREHOUSE"
  tag_id             = local.tag_ids[each.value.tag]
  tag_value          = each.value.value
}

# Same pattern as databases: an access role holds the privilege, functional roles receive it.
resource "snowflake_account_role" "warehouse" {
  for_each = var.warehouses

  name    = "${each.value.name}_USE"
  comment = "Runs queries on ${each.value.name}. Grant to roles, never to users."
}

resource "snowflake_grant_privileges_to_account_role" "warehouse_usage" {
  for_each = var.warehouses

  account_role_name = snowflake_account_role.warehouse[each.key].name
  privileges        = ["USAGE"]

  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.this[each.key].name
  }
}

resource "snowflake_grant_account_role" "warehouse_users" {
  for_each = local.warehouse_users

  role_name        = snowflake_account_role.warehouse[each.value.warehouse].name
  parent_role_name = each.value.member # functional role, provisioned by the identity team
}
