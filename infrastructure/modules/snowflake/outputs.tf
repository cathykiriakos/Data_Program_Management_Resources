# Read from the resources, so a test fails if a grant is removed.
output "role_grants" {
  description = "Every role-to-role grant, as CHILD > PARENT"
  value = [
    for g in concat(
      values(snowflake_grant_account_role.members),
      values(snowflake_grant_account_role.tagger),
      values(snowflake_grant_account_role.warehouse_users),
    ) : "${g.role_name} > ${g.parent_role_name}"
  ]
}

output "warehouse_usage" {
  description = "Privileges on each warehouse, as ROLE > WAREHOUSE > PRIVILEGE"
  value = flatten([
    for g in snowflake_grant_privileges_to_account_role.warehouse_usage : [
      for p in g.privileges : "${g.account_role_name} > ${g.on_account_object[0].object_name} > ${p}"
    ]
  ])
}
