# Data Standards Infrastructure

Terraform that enforces the data standards on Snowflake and Databricks from one YAML file. The reasoning is in `Data_Engineering_Standards/07_DE_Data_Standards_as_Code.md`.

**Version:** 1.1 | **Last Updated:** 2026-12 | **Status:** Reference code, tested with mocked providers, not yet applied to a live account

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

terraform -chdir=infrastructure/stacks/snowflake_account init
terraform -chdir=infrastructure/stacks/snowflake_account test

terraform -chdir=infrastructure/stacks/platform init
terraform -chdir=infrastructure/stacks/platform test
terraform -chdir=infrastructure/stacks/platform test -json -verbose \
  | python tools/mock_plan.py prod_matches_standards > plan.json
python tools/plan_policy.py --plan plan.json --environment prod
```

To see the gate block something, set `auto_suspend: 900` in `config/prod.yaml` and run the platform test again. The config check stops it first.

## First deployment

1. Copy `stacks/platform/backend.tf.example` to `backend.tf` in every stack, keep one backend block, and give each stack its own state key.
2. Run `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64` in each stack and commit the lock files.
3. Create the functional roles (Snowflake) and account groups (Databricks) named in `config/`. In Databricks, also create the `pii_readers` group. Do not create `PII_READERS` in Snowflake: step 5 does.
4. Apply `stacks/vocabulary` once per Databricks account.
5. Apply `stacks/snowflake_account` once per Snowflake account. If dev and staging share an account, that is still once.
6. Grant the new Snowflake role `PII_READERS` to the functional roles that may see PII.
7. Run `sql/databricks_mask_functions.sql` once per metastore.
8. In Databricks, give writer groups the Assigner role on the `pii_type` tag policy, and give compute users permission to use the cluster policy. The modules do not do this yet.
9. Apply `stacks/platform` to dev, then staging, then prod, using `examples/workflows/deploy.yml`.

## Later deployments

A merge to `main` deploys dev only. If it changes `standards/data_standards.yaml` or `modules/snowflake_account`, deploy in this order: `stacks/vocabulary` (Databricks tags), then `stacks/snowflake_account`, then `stacks/platform` for each environment. Otherwise the new rule is in Git but the live tags and masking policies are still the old ones.

## Upgrading from version 1.0

Version 1.0 kept the shared Snowflake objects in the platform state. If you applied it, move them before you apply anything, once per Snowflake account. This changes state only, not Snowflake. Run it with the backend of the environment that owns the objects.

```bash
terraform -chdir=infrastructure/stacks/platform state pull > platform.tfstate
terraform -chdir=infrastructure/stacks/snowflake_account state pull > account.tfstate
cp platform.tfstate platform.backup.tfstate

for r in snowflake_database.governance snowflake_schema.governance snowflake_account_role.pii_reader \
         snowflake_masking_policy.pii snowflake_tag.standard snowflake_tag.pii_type; do
  terraform state mv -state=platform.tfstate -state-out=account.tfstate \
    "module.snowflake[0].$r" "module.snowflake_account.$r"
done

terraform -chdir=infrastructure/stacks/snowflake_account state push "$PWD/account.tfstate"
terraform -chdir=infrastructure/stacks/platform state push "$PWD/platform.tfstate"
```

Then plan both stacks. Neither plan may delete anything. State files can hold sensitive values, so delete the local copies afterwards.

## One platform only

To use one platform only, change `platforms:` in the config file.
