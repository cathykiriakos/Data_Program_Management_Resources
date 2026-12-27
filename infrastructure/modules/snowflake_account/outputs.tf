output "tag_names" {
  value = concat([for t in snowflake_tag.standard : t.name], [snowflake_tag.pii_type.name])
}

output "tagger_privileges" {
  description = "What the tagger role holds, as ROLE > LEVEL > PRIVILEGE"
  value = flatten([
    for level, g in {
      DATABASE = snowflake_grant_privileges_to_account_role.tagger_database
      SCHEMA   = snowflake_grant_privileges_to_account_role.tagger_schema
      TAG      = snowflake_grant_privileges_to_account_role.tagger_apply
    } : [for p in g.privileges : "${g.account_role_name} > ${level} > ${p}"]
  ])
}
