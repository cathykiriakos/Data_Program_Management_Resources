output "tag_names" {
  value = concat([for t in snowflake_tag.standard : t.name], [snowflake_tag.pii_type.name])
}
