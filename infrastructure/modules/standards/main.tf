# Loads the standards and one environment config, checks the config against the
# standards, and hands both platform modules the same resolved objects.
terraform {
  required_version = ">= 1.11"
}

variable "standards_file" {
  type        = string
  description = "Path to data_standards.yaml"
}

variable "config_file" {
  type        = string
  description = "Path to the environment config YAML"
}

locals {
  std    = yamldecode(file(var.standards_file))
  cfg    = yamldecode(file(var.config_file))
  env    = local.cfg.environment
  env_id = lookup(local.std.naming.environments, local.env, "INVALID")

  # One entry per domain and layer: the unit both platforms build.
  containers = merge([
    for domain, d in local.cfg.domains : {
      for layer, l in d.layers : "${local.env_id}_${domain}_${layer}" => {
        name        = "${local.env_id}_${domain}_${layer}"
        domain      = domain
        layer       = layer
        description = l.description
        schemas     = l.schemas
        readers     = l.readers
        writers     = l.writers
        tags = {
          data_classification = l.classification
          domain              = "DOMAIN_${domain}"
          owner               = d.owner
          environment         = local.env
          cost_center         = d.cost_center
          project             = d.project
          managed_by          = "terraform"
        }
      }
    }
  ]...)

  warehouses = {
    for workload, w in local.cfg.warehouses : workload => {
      name            = "${workload}_${local.env_id}_WH"
      size            = w.size
      auto_suspend    = w.auto_suspend
      monthly_credits = w.monthly_credits
      description     = w.description
      users           = w.users
      tags = {
        data_classification = "INTERNAL"
        domain              = "DOMAIN_${w.domain}"
        owner               = w.owner
        environment         = local.env
        cost_center         = w.cost_center
        project             = w.project
        managed_by          = "terraform"
      }
    }
  }

  schema_names = flatten([for c in local.containers : keys(c.schemas)])
  principals = concat(
    flatten([for c in local.containers : concat(c.readers, c.writers)]),
    flatten([for w in local.warehouses : w.users]),
  )

  # Tags whose values are closed lists. The others (owner, cost_center, project) are free text.
  governed_tags = {
    data_classification = local.std.classification.tiers
    pii_type            = local.std.pii_types
    domain              = [for d in local.std.naming.domains : "DOMAIN_${d}"]
    environment         = keys(local.std.naming.environments)
    managed_by          = ["terraform"]
  }
}

output "standards" {
  value = local.std

  precondition {
    condition     = contains(keys(local.std.naming.environments), local.env)
    error_message = "Unknown environment '${local.env}'."
  }
  precondition {
    condition     = length(setsubtract(keys(local.cfg.domains), local.std.naming.domains)) == 0
    error_message = "Domain not in the approved taxonomy: ${join(", ", setsubtract(keys(local.cfg.domains), local.std.naming.domains))}."
  }
  precondition {
    condition     = alltrue([for c in local.containers : contains(local.std.naming.layers, c.layer)])
    error_message = "Layer must be one of ${join(", ", local.std.naming.layers)}."
  }
  precondition {
    condition     = alltrue([for c in local.containers : contains(local.std.classification.tiers, c.tags.data_classification)])
    error_message = "Every layer needs a classification from ${join(", ", local.std.classification.tiers)}."
  }
  precondition {
    condition     = alltrue([for s in local.schema_names : can(regex(local.std.naming.schema_pattern, s))])
    error_message = "Schema names must match ${local.std.naming.schema_pattern}."
  }
  precondition {
    condition     = length(setsubtract(keys(local.cfg.warehouses), local.std.naming.warehouse_workloads)) == 0
    error_message = "Warehouse workload must be one of ${join(", ", local.std.naming.warehouse_workloads)}."
  }
  precondition {
    condition     = alltrue([for w in local.warehouses : contains(try(local.std.warehouse.allowed_sizes[local.env], []), w.size)])
    error_message = "Warehouse size is not allowed in ${local.env}."
  }
  precondition {
    condition     = alltrue([for w in local.warehouses : length(w.users) > 0])
    error_message = "Every warehouse needs at least one role under users, or nobody can run queries on it."
  }
  precondition {
    condition     = alltrue([for w in local.warehouses : w.auto_suspend > 0 && w.auto_suspend <= local.std.warehouse.max_auto_suspend_seconds])
    error_message = "auto_suspend must be between 1 and ${local.std.warehouse.max_auto_suspend_seconds} seconds."
  }
  precondition {
    condition     = length(setintersection([for p in local.principals : upper(p)], [for p in local.std.grants.forbidden_principals : upper(p)])) == 0
    error_message = "Access must go to named groups, never to ${join(" or ", local.std.grants.forbidden_principals)}."
  }
}

output "environment" { value = local.env }
output "platforms" { value = local.cfg.platforms }
output "containers" { value = local.containers }
output "warehouses" { value = local.warehouses }
output "governed_tags" { value = local.governed_tags }
