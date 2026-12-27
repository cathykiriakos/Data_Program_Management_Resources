# Tags, masking policies and the roles around them belong to the Snowflake account, not to
# one environment. Apply this stack once per account, before any platform stack uses it.
terraform {
  required_version = ">= 1.11"
  required_providers {
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.25"
    }
  }
}

variable "standards_file" {
  type    = string
  default = "../../standards/data_standards.yaml"
}

variable "config_file" {
  type        = string
  default     = "../../config/prod.yaml"
  description = "Any valid environment config. Only the standards are used here."
}

provider "snowflake" {}

module "standards" {
  source         = "../../modules/standards"
  standards_file = var.standards_file
  config_file    = var.config_file
}

module "snowflake_account" {
  source = "../../modules/snowflake_account"

  standards     = module.standards.standards
  governed_tags = module.standards.governed_tags
}
