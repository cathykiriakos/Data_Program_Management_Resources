variable "standards" {
  type        = any
  description = "Output of modules/standards"
}

variable "environment" { type = string }
variable "containers" { type = any }

variable "mask_function_schema" {
  type        = string
  description = "catalog.schema that holds the mask functions from sql/databricks_mask_functions.sql"
}

variable "catalog_storage_root" {
  type        = string
  default     = null
  description = "Managed storage root for catalogs, for example abfss://... or s3://.... Null uses the metastore default."
}
