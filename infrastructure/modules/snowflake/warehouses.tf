locals {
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
