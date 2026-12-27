# Library Assessment: Freshness and Standards Enforcement

**Date:** 2026-12-27 | **Baseline commit:** `e653560` | **Scope:** all 60 documents and 2 tools in the library

## Verdict

The library is strong on breadth and structure. Its weak point was the gap between what it says is enforced and what would run.

- **Freshness is mixed.** Every linter passes, and the agentic pillar is current. Outside that pillar, 37 of 41 documents still carry their March 2026 text with few or no edits.
- **The IaC standard was mandatory but not implemented.** Terraform is required by a zero-tolerance rule, yet the library held three snippets. Two failed validation.
- **The main drift control could not work.** The nightly check read the wrong exit code, so it would have reported "no drift" every night.
- **Two binding standards contradict each other** on names, layers, environments, and classification tiers. This is still open and needs a governance decision.

This branch fixes the broken controls and adds working Terraform for Snowflake and Databricks. The contradiction is the most important thing left.

## Scorecard

Scores are a reviewer's judgment on a 1 to 5 scale, based on the evidence below. Use them as a baseline to repeat, not as a certification.

| Dimension | Before | After | Main reason |
|---|---|---|---|
| Structure and navigation | 5 | 5 | One document pattern per domain, index enforced by lint |
| Coverage | 4 | 4 | Six pillars and cross-domain standards. No privacy or records retention standard |
| Currency of facts | 3 | 3 | 44 ledger items still open or partly open, 9 of them P1 |
| Correctness of code samples | 3 | 4 | All blocks parse. Broken Terraform and drift samples fixed |
| Internal consistency | 2 | 2 | Two binding standards disagree. Needs owners, not an editor |
| Enforcement as code | 1 | 4 | From snippets to tested modules and a gate. Not yet applied to a live account |

## How it was tested

| Check | Result |
|---|---|
| Library linter and test suite at baseline | Clean, 106 tests passed |
| Parse every Python, YAML, and JSON block | 221 blocks, no syntax errors |
| Validate every Terraform block on Terraform 1.17.3, Snowflake provider 2.25.0, Databricks provider 1.149.0 | 2 of 3 failed |
| Run the drift step's shell logic with a simulated drift result | Reported 0 instead of 2 |
| Compare workflow jobs with the scripts they run | 9 jobs in 3 workflows ran repository code without checking it out |
| Compare versions and rules with vendor and regulator sources | See below |

A clean linter did not mean a correct library. The linter checks links, names, and wording. It does not run code.

## Freshness by area

| Area | Documents | State |
|---|---|---|
| Agentic AI | 19 | Current. Written November 2026 with dated sources |
| AI strategy addendum | 1 | Partly current. Bank model risk section was out of date |
| Data Engineering | 6 | March text. Terraform sections were broken, now fixed |
| Data Governance | 8 | March text. 5 of 8 untouched since March. One script uses a sign-in method being withdrawn |
| BI and ML | 12 | March text, 4 untouched since March. ML registry sample uses deprecated stages |
| Data Quality | 4 | March text. Python package pins about three years old |
| KPIs, RACI, incident, vendor, certification, semantic layer | 8 | March text. Legal notification clocks deferred to counsel |
| README and ledger | 2 | Current |

Date stamps cannot be trusted as a guide. 16 files are stamped 2026-03, and 29 carry no date.

## Findings

### Fixed in this branch

| # | Finding | Why it mattered |
|---|---|---|
| 1 | Drift alert could never fire (RL59) | Control DE-01 and KPI PH-DE-02 would report a false zero |
| 2 | Terraform backend and warehouse samples failed validation (RL60) | Anyone copying them would be stopped at `init` or `plan` |
| 3 | `--target` used to choose an environment (RL61) | The flag selects resources. It does not isolate environments |
| 4 | SR 11-7 cited as current (RL07) | Superseded by SR 26-2 on 17 April 2026. Notice added, remap still open |
| 5 | Cluster policy allowed Databricks Runtime 14.3 LTS (RL39) | Support ends 1 February 2027 |
| 6 | Governance deploy jobs had no checkout (RL65) | The jobs would fail on their first step |
| 7 | No working code behind the IaC standard | Added guide, modules, policy gate, tests, and pipelines |

### Open, in priority order

| # | Finding | Owner | Next step |
|---|---|---|---|
| 1 | DE and Governance standards disagree (RL62) | Governance Council | Decide the six points in section 14 of the new guide |
| 2 | Incident notification clocks not reviewed since March (RL48, RL49) | Legal | Confirm each clock. The RACI contradicts itself on one threshold |
| 3 | Audit AU-01 queries need correcting (RL63) | Data Governance | Test the replacement queries on an account |
| 4 | Snowflake password sign-in in code samples (RL64) | Data Engineering | Move to workload identity or key pair |
| 5 | AIUC-1 control IDs follow the March edition (RL01, RL02) | AI risk | Remap to the current release |
| 6 | SR 26-2 remap (RL07) | Model risk | Rewrite section 3.4.3 of the addendum |
| 7 | Python package pins (RL33) | Data Quality | Upgrade in a test branch |

The full list is in `REFRESH_LEDGER.md`.

## What was added

| Item | Location |
|---|---|
| Guide: data standards as code | `Data_Engineering_Standards/07_DE_Data_Standards_as_Code.md` |
| One rules file for both platforms | `infrastructure/standards/data_standards.yaml` |
| Terraform modules and stacks | `infrastructure/modules/`, `infrastructure/stacks/` |
| Policy gate, 10 rules, expiring waivers | `tools/plan_policy.py` |
| Deploy and drift pipelines to copy | `infrastructure/examples/workflows/` |
| CI for the Terraform code | `.github/workflows/terraform.yml` |

**Verified:** formatting, validation of both stacks, 8 Terraform tests, 144 Python tests, and the gate on a mocked production plan of 102 resources. These are the counts at the time of the assessment. Review fixes made afterwards added a Snowflake account stack and more tests.

**Not verified:** a real apply on Snowflake or Databricks, the SQL mask functions, and the deploy and drift pipelines running in GitHub. These need accounts.

## Next 90 days

| When | Action | Done when |
|---|---|---|
| Weeks 1 to 2 | Governance Council settles the six conflicts | `data_standards.yaml` approved |
| Weeks 2 to 4 | Apply to a sandbox on both platforms and test masking with real roles | Masked and clear reads both proven |
| Weeks 4 to 8 | Import one live domain. Run the gate in report-only mode | Empty plan, baseline published |
| Weeks 8 to 12 | Enforce on new objects. Test the drift alert on purpose | Alert received |
| Alongside | Add a job that validates Terraform blocks in the documents, and one date stamp for every file | Lint fails on a broken sample |

## Sources

Checked 2026-12-27. Items marked * were read as search summaries, not in full.

- Federal Reserve SR 26-2*: https://www.federalreserve.gov/supervisionreg/srletters/SR2602.htm
- OCC Bulletin 2026-13*: https://www.occ.gov/news-issuances/bulletins/2026/bulletin-2026-13.html
- Regulation (EU) 2026/1744*: https://eur-lex.europa.eu/eli/reg/2026/1744/oj
- Databricks Runtime support dates*: https://docs.databricks.com/aws/en/release-notes/runtime
- Databricks ABAC concepts*: https://docs.databricks.com/aws/en/data-governance/unity-catalog/abac/core-concepts
- Snowflake password sign-in timeline*: https://docs.snowflake.com/en/user-guide/security-mfa-rollout
- Snowflake COPY TAGS release note*: https://docs.snowflake.com/release-notes/2026/other/2026-04-02-create-table-copy-tags-ga
- Terraform S3 backend*: https://developer.hashicorp.com/terraform/language/backend/s3
- Snowflake provider v2.25.0, docs and schema: https://github.com/snowflakedb/terraform-provider-snowflake
- Databricks provider v1.149.0, docs and schema: https://github.com/databricks/terraform-provider-databricks
