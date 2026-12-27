# Data Standards as Code
## Enforcing Naming, Classification, Access, Masking, and Cost Standards with Terraform

**Document Owner:** Data Engineering Lead
**Domain:** Data Engineering
**Version:** 1.1 | **Last Updated:** 2026-12
**Classification:** Internal, Program Standard
**Review Cycle:** Semi-annual, and on every major provider release

> **Purpose:** `03_DE_Standards.md` says what the rules are. This document shows how each rule becomes a control that runs without anyone remembering it. The working code is in `infrastructure/`. It covers Snowflake and Databricks from one YAML file.

---

## Table of Contents

1. [The Idea in One Page](#1-the-idea-in-one-page)
2. [Who Owns What: Terraform, dbt, Catalog](#2-who-owns-what-terraform-dbt-catalog)
3. [Repository Layout](#3-repository-layout)
4. [The Standards File](#4-the-standards-file)
5. [Where Each Standard Is Enforced](#5-where-each-standard-is-enforced)
6. [Classification and Masking](#6-classification-and-masking)
7. [Access](#7-access)
8. [The Policy Gate](#8-the-policy-gate)
9. [Exceptions](#9-exceptions)
10. [Pipeline, State, and Identity](#10-pipeline-state-and-identity)
11. [Drift and Unmanaged Objects](#11-drift-and-unmanaged-objects)
12. [Adopting This on an Existing Platform](#12-adopting-this-on-an-existing-platform)
13. [Evidence for Audit](#13-evidence-for-audit)
14. [Known Limits and Open Decisions](#14-known-limits-and-open-decisions)

---

## 1. The Idea in One Page

A written standard depends on people reading it. A standard as code is checked at four points, and each point catches what the one before it cannot.

| Layer | When it runs | What it stops | Where |
|---|---|---|---|
| 1. Config check | `terraform plan` | A domain, tier, size, or group that is not in the standard | `infrastructure/modules/standards` |
| 2. Safe modules | `terraform plan` | Objects built without tags, comments, managed access, or a budget | `infrastructure/modules/snowflake`, `infrastructure/modules/databricks` |
| 3. Policy gate | CI, on the plan | Anything that bypasses the modules, plus destructive changes | `tools/plan_policy.py` |
| 4. Platform policy | Every query | Clear-text PII, in any table, whoever created it | Snowflake tag-based masking, Unity Catalog ABAC |

Drift detection then checks that the live platform still matches the code.

Layers 1 to 3 are preventive but only see changes that come through Terraform. Layer 4 protects data at run time. Drift detection and audit AU-01 are detective. A program that has only the first three has a gap wherever someone holds console access.

---

## 2. Who Owns What: Terraform, dbt, Catalog

The most common failure is two tools managing the same object. Draw the line once.

| Object | Owner | Reason |
|---|---|---|
| Databases, catalogs, schemas, warehouses, cluster policies | Terraform | Long-lived, few, high impact |
| Roles, grants, future grants | Terraform | Access must be reviewable as a diff |
| Tag vocabulary, masking policies, ABAC policies | Terraform | One definition for the whole platform |
| Tables, views, columns, tests | dbt | They change daily with business logic |
| Tag values on columns, such as `pii_type` | dbt, next to the model | The author knows which column holds PII |
| Business glossary, stewardship, approvals | Governance catalog | Business users work there, not in Git |

Terraform does not create tables here. dbt often rebuilds a table with `CREATE OR REPLACE`, and Terraform would report each rebuild as drift.

That rebuild has a side effect to plan for. Tags on the old table can be lost, and masking depends on them. On Snowflake, `COPY TAGS` on `CREATE OR REPLACE TABLE` has been generally available since April 2026. Confirm that your dbt adapter version uses it, or reapply tags in a post-hook. Add a dbt test that fails when a model marked as PII has an untagged column.

---

## 3. Repository Layout

```
infrastructure/
├── standards/
│   ├── data_standards.yaml     # The rules. One file, both platforms
│   └── waivers.yaml            # Time-boxed exceptions
├── config/
│   ├── dev.yaml                # What exists in each environment
│   ├── staging.yaml
│   └── prod.yaml
├── modules/
│   ├── standards/              # Reads both files, rejects bad config
│   ├── snowflake/              # Per environment: databases, warehouses, access
│   ├── snowflake_account/      # Per account: tags, masking policies, PII roles
│   └── databricks/
├── stacks/
│   ├── vocabulary/             # Databricks governed tags: one per account
│   ├── snowflake_account/      # Snowflake tags and masking: one per account
│   └── platform/               # Everything else: one state per environment
├── sql/                        # Mask functions the provider cannot create
└── examples/workflows/         # Deploy and drift pipelines to copy
```

**Rules go in `standards/`. Inventory goes in `config/`. Neither goes in a module.** To add a domain, edit one YAML file. No HCL changes.

```yaml
# config/prod.yaml
domains:
  FINANCE:
    owner: finance-data-engineering
    cost_center: CC-2001
    project: finance-analytics
    layers:
      GOLD:
        classification: CONFIDENTIAL
        description: "Certified finance data products"
        schemas: {finance: "Revenue facts and customer dimensions"}
        writers: [finance_pipeline]
        readers: [finance_analysts, bi_service]
```

On Snowflake, that entry creates the database `PROD_FINANCE_GOLD`, a managed-access schema, read and write access roles, their grants, and seven tags. On Databricks, it creates the catalog `prod_finance_gold`, a schema, grants, seven tags, and the masking policies.

---

## 4. The Standards File

`infrastructure/standards/data_standards.yaml` is read by Terraform and by the Python gate, so the two cannot disagree. Extract:

```yaml
naming:
  environments: {dev: DEV, staging: STG, prod: PROD}
  domains: [FINANCE, SALES, HR, CUSTOMER, OPERATIONS, RISK, PRODUCT]
  layers: [BRONZE, SILVER, GOLD]
classification:
  tiers: [PUBLIC, INTERNAL, CONFIDENTIAL, RESTRICTED, TOP_SECRET]
required_tags: [data_classification, domain, owner, environment, cost_center, project, managed_by]
retention_days: {dev: 1, staging: 7, prod: 90}
warehouse:
  max_auto_suspend_seconds: 300
```

A change to this file changes the rule everywhere. Treat it as a Major change under `05_DE_Config_Change_Management.md`, and use a `CODEOWNERS` entry so that the Data Governance Lead must approve it. A change to `config/` is a Minor change.

---

## 5. Where Each Standard Is Enforced

| Rule | Standard | Source | Built in by module | Checked by gate | Can be waived |
|---|---|---|---|---|---|
| DS-01 | Database and catalog naming | `03_DE_Standards.md` 1.1 | Yes, names are generated | Yes | Yes |
| DS-02 | Snowflake schemas use managed access | New in this document | Yes | Yes | Yes |
| DS-03 | Business description on every container | `03_DE_Standards.md` 2.2 | Yes | Yes | Yes |
| DS-04 | Warehouse naming, size, suspend, budget | `03_DE_Standards.md` 1.6, 9.2 | Yes | Yes | Yes |
| DS-05 | Time Travel by environment | `03_DE_Standards.md` 2.2 | Yes | Yes | Yes |
| DS-06 | Seven required tags | `03_DE_Standards.md` 9.1, 10.2 | Yes | Yes | No |
| DS-07 | No grants to everyone, no ALL, no grant option, no grants to users | `01_DE_Best_Practices.md` 3.3 | Yes | Yes | Yes |
| DS-08 | No password-based service users | `03_DE_Standards.md` 5.1 | Not applicable | Yes | No |
| DS-09 | Protected objects are not destroyed or replaced | New in this document | `prevent_destroy` | Yes | Yes |
| DS-10 | Cluster idle time is capped | `03_DE_Standards.md` 9.2 | Yes | Yes | Yes |

**Not enforced by Terraform.** Table and column naming, audit columns, surrogate keys, and data quality tests belong to dbt and CI. Do not claim Terraform coverage for them in an audit.

---

## 6. Classification and Masking

Two tags do different jobs.

- `data_classification` sits on containers. It drives access reviews and reporting.
- `pii_type` sits on columns. It triggers masking.

Set `pii_type` only on columns that hold PII. Any value masks the column, so there is no `NONE` value. This differs from the example in `01_DE_Best_Practices.md` section 7.2, which includes `NONE`.

**Snowflake.** The masking policies attach to the tag, not to each column. One policy per data type is required.

```hcl
resource "snowflake_tag" "pii_type" {
  database               = snowflake_database.governance.name
  schema                 = snowflake_schema.governance[local.gov.tag_schema].name
  name                   = "PII_TYPE"
  ordered_allowed_values = var.governed_tags["pii_type"]
  masking_policies       = [for p in snowflake_masking_policy.pii : p.fully_qualified_name]
}
```

Tags and policies belong to the account, so they live in `stacks/snowflake_account` with their own state. If each environment created them, two environments in one account would fight over the same objects.

Setting a tag needs `APPLY` on the tag as well as ownership of the table. The role `PII_TAGGERS` holds that right and every write role receives it, so dbt can tag what it builds. The same right lets a pipeline remove a tag, which removes the mask. The dbt test in section 2 and audit AU-02 are the checks for that.

**Databricks.** One attribute-based (ABAC) policy per catalog and mask function covers every current and future table.

```hcl
resource "databricks_policy_info" "pii_mask" {
  for_each = local.masks

  name                  = "pii_${each.value.function}"
  on_securable_type     = "CATALOG"
  on_securable_fullname = databricks_catalog.this[each.value.catalog].name
  for_securable_type    = "TABLE"
  policy_type           = "POLICY_TYPE_COLUMN_MASK"
  to_principals         = ["account users"]
  except_principals     = [var.standards.masking.reader_group]

  match_columns = [{ condition = each.value.condition, alias = "pii_col" }]
  column_mask   = { function_name = "${var.mask_function_schema}.${each.value.function}", on_column = "pii_col" }
}
```

`account users` is correct here because the policy restricts everyone except the named group. DS-07 blocks that principal in grants only.

**An untagged column is an unprotected column.** On both platforms the control is only as good as the tagging. Pair it with automated classification and with audit AU-02 in `04_DE_Auditing_Guide.md`.

---

## 7. Access

| Concern | Snowflake | Databricks |
|---|---|---|
| Who receives privileges | Access roles `{DB}_READ` and `{DB}_WRITE` | Account groups |
| Who receives access roles | Functional roles named in `config/` | Not applicable |
| Who can run queries | Roles listed under `users` for each warehouse, through `{WAREHOUSE}_USE` | Cluster policy permission, set by hand for now |
| New tables | Future grants on tables and views | Inherited from the catalog |
| Hand-made grants | Managed-access schemas stop object owners granting | `databricks_grants` is authoritative and removes them on the next apply |

`databricks_grants` overwrites every grant on the catalog. Import and review existing grants before the first apply, or people will lose access.

Group membership stays in the identity provider and syncs by SCIM. Terraform decides what a group can do. The identity team decides who is in it. That separation is what an auditor looks for.

---

## 8. The Policy Gate

Modules only protect people who use them. The gate reads the plan, so it also catches a raw resource in a side file.

```bash
terraform plan -var environment=prod -out=plan.tfplan
terraform show -json plan.tfplan > plan.json
python tools/plan_policy.py --plan plan.json --environment prod --evidence evidence.json
```

Example of a blocked change:

```
[DS-04] snowflake_warehouse.adhoc: auto_suspend must be 1 to 300 seconds, got 3600
[DS-06] snowflake_warehouse.adhoc: missing required tags: data_classification, domain, owner, environment, cost_center, project, managed_by
[DS-07] databricks_grants.quick_fix: grant to 'account users' is not allowed
plan_policy: 3 blocking, 0 waived, 10 rules checked
```

Some values are only known after apply. If a grant's recipient or privileges are unknown, the gate blocks it, because the value could turn out to be `PUBLIC`.

Exit code 0 means clean or waived, 1 means blocked, and 2 means the input could not be read. A gate that cannot read its input must never pass.

**Why Python and not OPA or Sentinel.** The team already reads Python, the rules are data in YAML, and the tests run in the existing pytest suite. OPA with Conftest is a good choice when the same policies must cover Kubernetes and cloud resources as well. Sentinel needs HCP Terraform or Terraform Enterprise. Moving later is cheap because the thresholds are not in the code.

---

## 9. Exceptions

Exceptions follow `03_DE_Standards.md` section 10, but expire by themselves.

```yaml
waivers:
  - id: EXC-2026-001
    rule: DS-04
    address: module.snowflake[0].snowflake_warehouse.this["ML"]
    reason: "Quarter-end model refresh needs a longer suspend window"
    compensating_control: "Resource monitor lowered to 200 credits"
    approved_by: ["de-lead", "dg-lead"]
    expires: 2027-01-31
```

The gate rejects a waiver that is expired, incomplete, signed by fewer than two people, or aimed at a rule that cannot be waived. A waiver covers one rule on one resource.

The gate checks that two names are listed. It cannot prove that they agreed. The pull request approval, enforced by `CODEOWNERS` and branch protection, is that proof.

---

## 10. Pipeline, State, and Identity

```
Pull request ── fmt, validate, terraform test (mocked) ── policy gate on mocked plan ── review
     │
   merge
     │
Plan (read-only identity) ── policy gate ── evidence saved ── approval ── apply the saved plan
```

| Topic | Rule |
|---|---|
| What is applied | The exact plan file that was reviewed. Never plan again at apply time |
| Environments | One state per environment, plus one per account for shared objects. Select with config and backend settings, never with `-target` |
| State location | Remote, encrypted, versioned. Azure Storage locks with blob leases. S3 uses `use_lockfile` |
| State access | Treat state as sensitive. Only the pipeline identities can read it |
| Sign-in | Workload identity federation. No stored passwords or keys. Both providers support it |
| Separation of duties | The plan identity is read-only. The apply identity sits behind a protected GitHub environment |
| Versions | Pin providers in code and commit `.terraform.lock.hcl` for every platform you run on |

Working files: `infrastructure/examples/workflows/deploy.yml` and `infrastructure/examples/workflows/drift.yml`.

---

## 11. Drift and Unmanaged Objects

These are two different problems and need two controls.

| Question | Control | Blind spot |
|---|---|---|
| Did someone change an object we manage? | Nightly `plan -detailed-exitcode` | Objects that were never in state |
| Did someone create an object outside Terraform? | Inventory query, owner check (AU-01) | Objects made with the Terraform role |

For the second control, compare containers with their owner. dbt owns tables by design, so a check on every table reports false findings.

```sql
-- Snowflake: containers not owned by the deployment role
SELECT database_name, database_owner, created
FROM snowflake.account_usage.databases
WHERE deleted IS NULL
  AND database_owner <> 'TERRAFORM_ROLE';

SHOW WAREHOUSES;
SELECT "name", "owner", "created_on"
FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
WHERE "owner" <> 'TERRAFORM_ROLE';
```

```sql
-- Databricks: catalogs not owned by the deployment principal
SELECT catalog_name, catalog_owner, created
FROM system.information_schema.catalogs
WHERE catalog_owner <> 'terraform-deploy';
```

The strongest control is to remove the ability: no human holds `CREATE DATABASE` or `CREATE CATALOG` in production, and break-glass use raises an alert.

---

## 12. Adopting This on an Existing Platform

Do not start by blocking people.

| Phase | Work | Exit test |
|---|---|---|
| 1. Agree | Settle the open decisions in section 14. Fill in `data_standards.yaml` | Governance Council approves the file |
| 2. Observe | Run the gate in report-only mode. Count violations by rule | Baseline published |
| 3. Import | Bring one domain under Terraform with `import` blocks. Aim for a plan with no changes | Empty plan for that domain |
| 4. Enforce new | Block violations on new objects. Waive old ones with an end date | No new violations for 30 days |
| 5. Burn down | Fix or retire waived objects, domain by domain | Waiver count reaches zero |
| 6. Close the door | Remove human create rights in production | AU-01 returns no rows for a quarter |

Renaming a live database breaks every consumer. Import it under its current name, waive DS-01, and rename it with the next breaking release.

---

## 13. Evidence for Audit

| Control | Evidence | Produced by |
|---|---|---|
| Changes are approved | Pull request, environment approval | GitHub |
| Changes meet the standard | `evidence.json`: standards version, resources checked, result, waivers | `tools/plan_policy.py` |
| Exceptions are managed | Git history of `waivers.yaml` | Git |
| DE-01, no drift | Nightly run log and drift tickets | `drift.yml` |
| AU-01, no unmanaged objects | Query output | Second line, run independently |

**KPIs.** These feed the registry in `06_DE_KPIs_and_Benchmarking.md`: IaC coverage (PH-DE-01), drift incidents (PH-DE-02), open waivers, and waivers past 90 days.

**Test the control, not only its output.** Once a quarter, change a comment by hand in dev and confirm that a ticket appears the next morning. A drift alert that has never fired is not evidence that there is no drift.

---

## 14. Known Limits and Open Decisions

**Limits**

- The code is validated against Snowflake provider 2.25.0 and Databricks provider 1.149.0 with mocked providers. It has not been applied to a live account. Run it in a sandbox first.
- The Databricks provider has no resource for SQL functions. `infrastructure/sql/databricks_mask_functions.sql` must run before the platform stack.
- Databricks mask functions here cover string and date columns. A PII column of another type needs its own function and an entry in `data_standards.yaml`.
- Functional roles and account groups must exist before the first apply. The exception is `PII_READERS` in Snowflake, which the account stack creates.
- On Databricks, two permissions are still set by hand: Assigner on the `pii_type` tag policy for writer groups, and use of the cluster policy.
- The first apply on a new Snowflake account needs an existing warehouse, because the provider reads tag references through one.
- The gate checks tags on databases, catalogs, and warehouses. Column tags are checked in dbt.

**Decisions the owners must make.** The library's own standards disagree on these points. The code follows the Data Engineering version, and each one is a value in YAML.

| Topic | Data Engineering | Data Governance | Used here |
|---|---|---|---|
| Database name | `{ENV}_{DOMAIN}_{LAYER}` | `{ENV}_{DOMAIN}`, layer is the schema | Data Engineering |
| Layer names | Bronze, Silver, Gold | Raw, Staged, Curated, Published | Data Engineering |
| Middle environment | `STG` | `QA` | `STG` |
| Classification tiers | Five, with `TOP_SECRET` | Four | Five |
| Primary key | `{table}_key` | `{table}_id` | Not enforced here |
| Retention driver | Environment | Classification | Environment |

A machine cannot enforce two answers. Settle these before phase 2.
