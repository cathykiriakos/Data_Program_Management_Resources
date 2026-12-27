variable "standards" {
  type        = any
  description = "Output of modules/standards"
}

variable "governed_tags" { type = map(list(string)) }
