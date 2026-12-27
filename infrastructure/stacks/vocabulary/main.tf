# Databricks governed tags belong to the account, not to one environment, so they have
# their own state. Apply this stack once, before any platform stack.
terraform {
  required_version = ">= 1.11"
  required_providers {
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.149"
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

provider "databricks" {}

module "standards" {
  source         = "../../modules/standards"
  standards_file = var.standards_file
  config_file    = var.config_file
}

resource "databricks_tag_policy" "governed" {
  for_each = module.standards.governed_tags

  tag_key     = each.key
  description = "Governed tag from data_standards.yaml"
  values      = [for v in each.value : { name = v }]

  # Deleting a governed tag that an ABAC policy references can break queries.
  lifecycle { prevent_destroy = true }
}
