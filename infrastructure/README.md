# Data Standards Infrastructure

Terraform that enforces the data standards on Snowflake and Databricks from one YAML file. The reasoning is in `Data_Engineering_Standards/07_DE_Data_Standards_as_Code.md`.

**Version:** 1.0 | **Last Updated:** 2026-12 | **Status:** Reference code, tested with mocked providers, not yet applied to a live account

## What to edit

| To do this | Edit | Change tier |
|---|---|---|
| Add a domain, layer, schema, or reader group | `config/<env>.yaml` | Minor |
| Change a rule or threshold | `standards/data_standards.yaml` | Major |
| Grant a time-boxed exception | `standards/waivers.yaml` | Two approvers |
| Add a new kind of rule | `tools/plan_policy.py`, plus a test and an entry under `rules:` | Major |

## Try it without any accounts

Needs Terraform 1.11 or later and Python 3.11 or later. Run from the repository root.

```bash
pip install -r requirements-dev.txt
pytest tools/tests

terraform -chdir=infrastructure/modules/standards init
terraform -chdir=infrastructure/modules/standards test

terraform -chdir=infrastructure/stacks/platform init
terraform -chdir=infrastructure/stacks/platform test
terraform -chdir=infrastructure/stacks/platform test -json -verbose \
  | python tools/mock_plan.py prod_matches_standards > plan.json
python tools/plan_policy.py --plan plan.json --environment prod
```

To see the gate block something, set `auto_suspend: 900` in `config/prod.yaml` and run the platform test again. The config check stops it first.

## First deployment

1. Copy `stacks/platform/backend.tf.example` to `backend.tf` in both stacks, and keep one backend block.
2. Run `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64` in each stack and commit the lock files.
3. Create the functional roles and account groups named in `config/`, including `pii_readers`.
4. Apply `stacks/vocabulary` once per Databricks account.
5. Run `sql/databricks_mask_functions.sql` once per metastore.
6. Apply `stacks/platform` to dev, then staging, then prod, using `examples/workflows/deploy.yml`.

To use one platform only, change `platforms:` in the config file.
