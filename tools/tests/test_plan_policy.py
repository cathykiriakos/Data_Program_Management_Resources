"""Each rule gets one compliant baseline and one targeted break."""

from __future__ import annotations

import copy
import datetime as dt
import json

import pytest
import yaml

import plan_policy as pp

TODAY = dt.date(2026, 12, 27)
STANDARDS = yaml.safe_load((pp.INFRA / "standards" / "data_standards.yaml").read_text(encoding="utf-8"))
DB, WH, CAT = "PROD_FINANCE_GOLD", "TRANSFORM_PROD_WH", "prod_finance_gold"


def change(rtype: str, name: str, after: dict | None, actions=("create",), unknown: dict | None = None) -> dict:
    return {
        "address": f"{rtype}.{name}",
        "type": rtype,
        "mode": "managed",
        "change": {"actions": list(actions), "after": after, "after_unknown": unknown or {}},
    }


def snowflake_tag(kind: str, target: str, tag: str) -> dict:
    after = {
        "object_type": kind,
        "object_identifiers": [f'"{target}"'],
        "tag_id": f'"GOVERNANCE"."TAGS"."{tag.upper()}"',
        "tag_value": "x",
    }
    return change("snowflake_tag_association", f"{target}_{tag}", after)


def compliant() -> dict:
    changes = [
        change("snowflake_database", "db", {"name": DB, "comment": "Finance", "data_retention_time_in_days": 90}),
        change("snowflake_database", "gov", {"name": "GOVERNANCE", "comment": "x", "data_retention_time_in_days": 90}),
        change("snowflake_schema", "s", {"name": "FINANCE", "comment": "x", "with_managed_access": "true"}),
        change(
            "snowflake_warehouse",
            "wh",
            {"name": WH, "comment": "x", "warehouse_size": "LARGE", "auto_suspend": 120},
            unknown={"resource_monitor": True},
        ),
        change("databricks_catalog", "cat", {"name": CAT, "comment": "Finance"}),
        change("snowflake_grant_privileges_to_account_role", "g", {"account_role_name": "R", "privileges": ["USAGE"]}),
        change("databricks_grants", "g", {"grant": [{"principal": "analysts", "privileges": ["SELECT"]}]}),
        change(
            "databricks_cluster_policy",
            "p",
            {"definition": json.dumps({"autotermination_minutes": {"type": "range", "maxValue": 60}})},
        ),
    ]
    for tag in STANDARDS["required_tags"]:
        changes.append(snowflake_tag("DATABASE", DB, tag))
        changes.append(snowflake_tag("WAREHOUSE", WH, tag))
        after = {"entity_type": "catalogs", "entity_name": CAT, "tag_key": tag, "tag_value": "x"}
        changes.append(change("databricks_entity_tag_assignment", tag, after))
    return {"resource_changes": changes}


def edit(address: str, **fields) -> dict:
    plan = compliant()
    target = next(c for c in plan["resource_changes"] if c["address"] == address)
    target["change"]["after"].update(fields)
    return plan


def add(*changes: dict) -> dict:
    plan = compliant()
    plan["resource_changes"] += changes
    return plan


def run(plan: dict, waivers: list[dict] | None = None, env: str = "prod") -> list[pp.Violation]:
    return pp.evaluate(plan, STANDARDS, waivers or [], env, TODAY)


def test_compliant_plan_is_clean():
    assert run(compliant()) == []


GRANT = "snowflake_grant_privileges_to_account_role.g"
BREAKS = [
    ("DS-01", edit("snowflake_database.db", name="PROD_FIN_GOLD")),
    ("DS-01", edit("snowflake_database.db", name="DEV_FINANCE_GOLD")),
    ("DS-01", edit("databricks_catalog.cat", name="PROD_FINANCE_GOLD")),
    ("DS-02", edit("snowflake_schema.s", with_managed_access="default")),
    ("DS-03", edit("snowflake_database.db", comment=" ")),
    ("DS-04", edit("snowflake_warehouse.wh", warehouse_size="X4LARGE")),
    ("DS-04", edit("snowflake_warehouse.wh", auto_suspend=0)),
    ("DS-04", edit("snowflake_warehouse.wh", auto_suspend=3600)),
    ("DS-04", edit("snowflake_warehouse.wh", name="MY_WH")),
    ("DS-05", edit("snowflake_database.db", data_retention_time_in_days=1)),
    ("DS-07", edit(GRANT, account_role_name="PUBLIC")),
    ("DS-07", edit(GRANT, privileges=["OWNERSHIP"])),
    ("DS-07", edit(GRANT, all_privileges=True)),
    ("DS-07", edit(GRANT, with_grant_option=True)),
    ("DS-07", edit("databricks_grants.g", grant=[{"principal": "account users", "privileges": ["SELECT"]}])),
    ("DS-07", edit("databricks_grants.g", grant=[{"principal": "a", "privileges": ["ALL_PRIVILEGES"]}])),
    ("DS-07", add(change("snowflake_grant_account_role", "u", {"role_name": "R", "user_name": "JANE"}))),
    ("DS-08", add(change("snowflake_legacy_service_user", "u", {"name": "SVC"}))),
    ("DS-09", add(change("snowflake_tag", "t", None, actions=("delete",)))),
    ("DS-09", add(change("databricks_schema", "t", {"name": "s", "comment": "x"}, actions=("delete", "create")))),
    ("DS-10", edit("databricks_cluster_policy.p", definition="{}")),
    ("DS-10", edit("databricks_cluster_policy.p", definition='{"autotermination_minutes":{"type":"fixed","value":0}}')),
]


@pytest.mark.parametrize(("rule", "plan"), BREAKS)
def test_break_is_caught(rule, plan):
    assert rule in {v.rule for v in run(plan)}


def test_missing_resource_monitor_is_caught():
    plan = compliant()
    wh = next(c for c in plan["resource_changes"] if c["type"] == "snowflake_warehouse")
    wh["change"]["after_unknown"] = {}
    assert [v.message for v in run(plan)] == ["no resource monitor attached"]


@pytest.mark.parametrize("kind", ["snowflake_tag_association", "databricks_entity_tag_assignment"])
def test_missing_tag_is_caught(kind):
    plan = compliant()
    plan["resource_changes"].remove(next(c for c in plan["resource_changes"] if c["type"] == kind))
    assert [v.rule for v in run(plan)] == ["DS-06"]


@pytest.mark.parametrize(
    ("address", "unknown"),
    [
        (GRANT, {"account_role_name": True}),
        (GRANT, {"privileges": True}),
        (GRANT, {"privileges": [False, True]}),
        ("databricks_grants.g", {"grant": True}),
        ("databricks_grants.g", {"grant": [{"principal": True, "privileges": [False]}]}),
        ("databricks_grants.g", {"grant": [{"privileges": [True]}]}),
    ],
)
def test_unknown_grant_is_blocked(address, unknown):
    plan = compliant()
    target = next(c for c in plan["resource_changes"] if c["address"] == address)
    target["change"]["after_unknown"] = unknown
    assert [v.rule for v in run(plan)] == ["DS-07"]


def test_known_grant_with_unknown_id_is_clean():
    plan = compliant()
    for c in plan["resource_changes"]:
        if "grant" in c["type"]:
            c["change"]["after_unknown"] = {"id": True, "privileges": [False], "grant": [{"privileges": [False]}]}
    assert run(plan) == []


def test_unknown_single_grant_is_blocked():
    grant = change("databricks_grant", "g", {"privileges": ["SELECT"]}, unknown={"principal": True})
    assert [v.rule for v in run(add(grant))] == ["DS-07"]


def test_shared_database_keeps_its_own_retention_in_every_environment():
    gov = change("snowflake_database", "gov", {"name": "GOVERNANCE", "comment": "x", "data_retention_time_in_days": 90})
    assert run({"resource_changes": [gov]}, env="dev") == []
    gov["change"]["after"]["data_retention_time_in_days"] = 1
    assert [v.rule for v in run({"resource_changes": [gov]}, env="dev")] == ["DS-05"]


def waiver(**fields) -> dict:
    base = {
        "id": "EXC-1",
        "rule": "DS-04",
        "address": "snowflake_warehouse.wh",
        "reason": "x",
        "compensating_control": "x",
        "approved_by": ["de-lead", "dg-lead"],
        "expires": dt.date(2027, 1, 31),
    }
    return {**base, **fields}


def test_valid_waiver_covers_only_its_resource():
    results = run(edit("snowflake_warehouse.wh", auto_suspend=900), [waiver()])
    assert [v.waiver for v in results] == ["EXC-1"]
    other = run(edit("snowflake_warehouse.wh", auto_suspend=900), [waiver(address="snowflake_warehouse.other")])
    assert [v.waiver for v in other] == [None]


@pytest.mark.parametrize(
    "fields",
    [
        {"expires": dt.date(2026, 12, 26)},
        {"expires": "soon"},
        {"approved_by": ["de-lead", "de-lead"]},
        {"approved_by": "de-lead"},
        {"rule": "DS-06"},
        {"rule": "DS-99"},
        {"reason": ""},
    ],
)
def test_bad_waiver_blocks(fields):
    results = run(edit("snowflake_warehouse.wh", auto_suspend=900), [waiver(**fields)])
    assert "WAIVER" in {v.rule for v in results}
    assert all(v.waiver is None for v in results)


def test_rules_match_standards_file():
    broken = copy.deepcopy(STANDARDS)
    del broken["rules"]["DS-10"]
    with pytest.raises(ValueError):
        pp.evaluate(compliant(), broken, [], "prod", TODAY)


def test_cli_writes_evidence(tmp_path):
    plan, evidence = tmp_path / "plan.json", tmp_path / "evidence.json"
    plan.write_text(json.dumps(edit("snowflake_warehouse.wh", auto_suspend=900)))
    args = ["--plan", str(plan), "--environment", "prod", "--evidence", str(evidence), "--today", "2026-12-27"]
    assert pp.main(args) == 1
    record = json.loads(evidence.read_text())
    assert (record["result"], record["violations"][0]["rule"]) == ("fail", "DS-04")


@pytest.mark.parametrize("content", ["not json", "{}"])
def test_cli_rejects_bad_plan(tmp_path, content):
    plan = tmp_path / "plan.json"
    plan.write_text(content)
    assert pp.main(["--plan", str(plan), "--environment", "prod"]) == 2
