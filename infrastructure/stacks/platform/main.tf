# One root for every environment. Only the config file, state key and credentials differ.
terraform {
  required_version = ">= 1.11"
  required_providers {
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.25"
    }
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.149"
    }
  }
}

variable "environment" {
  type        = string
  description = "dev, staging or prod. Selects config/<environment>.yaml"
  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "Environment must be dev, staging or prod."
  }
}

variable "config_dir" {
  type    = string
  default = "../../config"
}

variable "standards_file" {
  type    = string
  default = "../../standards/data_standards.yaml"
}

variable "mask_function_schema" {
  type        = string
  default     = "governance.policies"
  description = "Unity Catalog schema that holds the mask functions"
}

variable "catalog_storage_root" {
  type    = string
  default = null
}

# Credentials come from environment variables or workload identity. None are declared here.
provider "snowflake" {}
provider "databricks" {}

module "standards" {
  source         = "../../modules/standards"
  standards_file = var.standards_file
  config_file    = "${var.config_dir}/${var.environment}.yaml"
}

module "snowflake" {
  source = "../../modules/snowflake"
  count  = contains(module.standards.platforms, "snowflake") ? 1 : 0

  standards     = module.standards.standards
  environment   = module.standards.environment
  containers    = module.standards.containers
  warehouses    = module.standards.warehouses
  governed_tags = module.standards.governed_tags
}

module "databricks" {
  source = "../../modules/databricks"
  count  = contains(module.standards.platforms, "databricks") ? 1 : 0

  standards            = module.standards.standards
  environment          = module.standards.environment
  containers           = module.standards.containers
  mask_function_schema = var.mask_function_schema
  catalog_storage_root = var.catalog_storage_root
}
