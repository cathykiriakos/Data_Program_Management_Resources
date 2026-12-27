variable "standards" {
  type        = any
  description = "Output of modules/standards"
}

variable "environment" { type = string }
variable "containers" { type = any }
variable "warehouses" { type = any }
variable "governed_tags" { type = map(list(string)) }
