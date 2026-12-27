"""Policy gate for Terraform plans.

Reads a plan (terraform show -json plan.tfplan), the data standards, and the waiver
register. Reports every resource that breaks a standard, whichever module created it.

Usage:
  python tools/plan_policy.py --plan plan.json --environment prod \
      [--standards PATH] [--waivers PATH] [--evidence out.json] [--today YYYY-MM-DD]
Exit code 0 when clean or fully waived, 1 when any violation remains, 2 on bad input.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import sys
from collections.abc import Callable, Iterator
from dataclasses import asdict, dataclass
from pathlib import Path

import yaml

INFRA = Path(__file__).resolve().parent.parent / "infrastructure"
CONTAINERS = ("snowflake_database", "databricks_catalog")
WAIVER_FIELDS = ("id", "rule", "address", "reason", "compensating_control", "approved_by", "expires")


@dataclass(frozen=True)
class Violation:
    rule: str
    address: str
    message: str
    waiver: str | None = None


@dataclass(frozen=True)
class Resource:
    address: str
    type: str
    actions: tuple[str, ...]
    after: dict
    unknown: dict

    def is_set(self, field: str) -> bool:
        """True when the field has a value now or will have one after apply."""
        return bool(self.after.get(field)) or bool(self.unknown.get(field))


class Plan:
    def __init__(self, document: dict, standards: dict, environment: str) -> None:
        if "resource_changes" not in document:
            raise ValueError("plan has no resource_changes; pass the output of 'terraform show -json'")
        if environment not in standards["naming"]["environments"]:
            raise ValueError(f"unknown environment '{environment}'")
        self.std = standards
        self.env = environment
        self.env_id = standards["naming"]["environments"][environment]
        self.all = [
            Resource(
                address=rc["address"],
                type=rc["type"],
                actions=tuple(rc["change"]["actions"]),
                after=rc["change"].get("after") or {},
                unknown=rc["change"].get("after_unknown") or {},
            )
            for rc in document["resource_changes"]
            if rc.get("mode", "managed") == "managed"
        ]
        # Resources that will exist after the apply.
        self.live = [r for r in self.all if r.after]

    def of(self, *types: str) -> Iterator[Resource]:
        return (r for r in self.live if r.type in types)


Found = Iterator[tuple[str, str]]


def container_names(plan: Plan) -> Found:
    naming = plan.std["naming"]
    pattern = re.compile(rf"{plan.env_id}_({'|'.join(naming['domains'])})_({'|'.join(naming['layers'])})")
    for r in plan.of(*CONTAINERS):
        name = r.after.get("name") or ""
        expected = name.upper() if r.type == "snowflake_database" else name.lower()
        if name.upper() in naming["platform_databases"]:
            continue
        if not pattern.fullmatch(name.upper()) or name != expected:
            yield r.address, f"name '{name}' does not follow {plan.env_id}_DOMAIN_LAYER"


def managed_access(plan: Plan) -> Found:
    for r in plan.of("snowflake_schema"):
        if str(r.after.get("with_managed_access")).lower() != "true":
            yield r.address, "schema must set with_managed_access = true"


def descriptions(plan: Plan) -> Found:
    for r in plan.of(*CONTAINERS, "snowflake_schema", "databricks_schema", "snowflake_warehouse"):
        if not (r.after.get("comment") or "").strip():
            yield r.address, "comment is missing"


def warehouses(plan: Plan) -> Found:
    rules = plan.std["warehouse"]
    sizes, limit = rules["allowed_sizes"][plan.env], rules["max_auto_suspend_seconds"]
    pattern = re.compile(rf"({'|'.join(plan.std['naming']['warehouse_workloads'])})_{plan.env_id}_WH")
    for r in plan.of("snowflake_warehouse"):
        name, suspend = r.after.get("name") or "", r.after.get("auto_suspend")
        if not pattern.fullmatch(name):
            yield r.address, f"name '{name}' does not follow WORKLOAD_{plan.env_id}_WH"
        if r.after.get("warehouse_size") not in sizes:
            yield r.address, f"size {r.after.get('warehouse_size')} is not allowed in {plan.env}"
        if not suspend or suspend > limit:
            yield r.address, f"auto_suspend must be 1 to {limit} seconds, got {suspend}"
        if not r.is_set("resource_monitor"):
            yield r.address, "no resource monitor attached"


def retention(plan: Plan) -> Found:
    for r in plan.of("snowflake_database"):
        shared = (r.after.get("name") or "").upper() in plan.std["naming"]["platform_databases"]
        expected = plan.std["snowflake_governance"]["retention_days"] if shared else plan.std["retention_days"][plan.env]
        actual = r.after.get("data_retention_time_in_days")
        if actual != expected:
            yield r.address, f"retention must be {expected} days, got {actual}"


def required_tags(plan: Plan) -> Found:
    tags: dict[tuple[str, str], set[str]] = {}
    for r in plan.of("snowflake_tag_association"):
        tag = (r.after.get("tag_id") or "").split(".")[-1].strip('"').lower()
        for target in r.after.get("object_identifiers") or []:
            tags.setdefault((r.after["object_type"], (target or "").strip('"')), set()).add(tag)
    for r in plan.of("databricks_entity_tag_assignment"):
        if r.after.get("entity_type") == "catalogs":
            tags.setdefault(("CATALOG", r.after["entity_name"]), set()).add(r.after["tag_key"])

    kinds = {"snowflake_database": "DATABASE", "snowflake_warehouse": "WAREHOUSE", "databricks_catalog": "CATALOG"}
    for r in plan.of(*kinds):
        name = r.after.get("name") or ""
        if name.upper() in plan.std["naming"]["platform_databases"]:
            continue
        missing = [t for t in plan.std["required_tags"] if t not in tags.get((kinds[r.type], name), set())]
        if missing:
            yield r.address, f"missing required tags: {', '.join(missing)}"


GRANT_FIELDS = {
    "snowflake": ("account_role_name", "parent_role_name", "privileges", "all_privileges", "with_grant_option", "user_name"),
    "databricks_grant": ("principal", "privileges"),
    "databricks_grants": ("grant",),
}


def has_unknown(value: object) -> bool:
    """True when any part of an after_unknown value is only known after apply."""
    if isinstance(value, dict):
        return any(has_unknown(v) for v in value.values())
    if isinstance(value, list):
        return any(has_unknown(v) for v in value)
    return value is True


def grants(plan: Plan) -> Found:
    principals = {p.upper() for p in plan.std["grants"]["forbidden_principals"]}
    privileges = {p.upper() for p in plan.std["grants"]["forbidden_privileges"]}

    def check(address: str, principal: str | None, granted: list[str]) -> Found:
        if (principal or "").strip('"').upper() in principals:
            yield address, f"grant to '{principal}' is not allowed"
        for privilege in sorted({p.upper() for p in granted} & privileges):
            yield address, f"privilege {privilege} is not allowed"

    for r in plan.live:
        # A value the gate cannot read could turn out to be PUBLIC, so it blocks.
        kind = "snowflake" if r.type.startswith("snowflake_grant_") else r.type
        for field in GRANT_FIELDS.get(kind, ()):
            if has_unknown(r.unknown.get(field)):
                yield r.address, f"{field} is not known at plan time, so the grant cannot be checked"

        if r.type.startswith("snowflake_grant_"):
            principal = r.after.get("account_role_name") or r.after.get("parent_role_name")
            yield from check(r.address, principal, r.after.get("privileges") or [])
            if r.after.get("all_privileges"):
                yield r.address, "all_privileges is not allowed"
            if r.after.get("with_grant_option"):
                yield r.address, "with_grant_option is not allowed"
            if r.after.get("user_name"):
                yield r.address, "grant roles to roles, not to individual users"
        elif r.type == "databricks_grants":
            for g in r.after.get("grant") or []:
                yield from check(r.address, g.get("principal"), g.get("privileges") or [])
        elif r.type == "databricks_grant":
            yield from check(r.address, r.after.get("principal"), r.after.get("privileges") or [])


def password_users(plan: Plan) -> Found:
    for r in plan.of("snowflake_legacy_service_user"):
        yield r.address, "legacy service users sign in with a password; use snowflake_service_user"


def destroys(plan: Plan) -> Found:
    protected = set(plan.std["protected_resource_types"])
    for r in plan.all:
        if r.type in protected and "delete" in r.actions:
            verb = "replaced" if "create" in r.actions else "destroyed"
            yield r.address, f"protected object would be {verb}"


def cluster_policies(plan: Plan) -> Found:
    limit = plan.std["cluster_policy"]["max_autotermination_minutes"]
    for r in plan.of("databricks_cluster_policy"):
        if not r.after.get("definition"):
            yield r.address, "policy definition is not known at plan time"
            continue
        rule = json.loads(r.after["definition"]).get("autotermination_minutes", {})
        cap = rule.get("value") if rule.get("type") == "fixed" else rule.get("maxValue")
        if not cap or cap > limit:
            yield r.address, f"autotermination_minutes must be capped at {limit}"


RULES: dict[str, Callable[[Plan], Found]] = {
    "DS-01": container_names,
    "DS-02": managed_access,
    "DS-03": descriptions,
    "DS-04": warehouses,
    "DS-05": retention,
    "DS-06": required_tags,
    "DS-07": grants,
    "DS-08": password_users,
    "DS-09": destroys,
    "DS-10": cluster_policies,
}


def usable_waivers(waivers: list[dict], standards: dict, today: dt.date) -> tuple[dict, list[Violation]]:
    """Index valid waivers by (rule, address). An invalid waiver is itself a violation."""
    usable: dict[tuple[str, str], str] = {}
    problems: list[Violation] = []
    for w in waivers:
        where = f"waiver {w.get('id', '(no id)')}"
        missing = [f for f in WAIVER_FIELDS if not w.get(f)]
        if missing:
            problems.append(Violation("WAIVER", where, f"missing {', '.join(missing)}"))
        elif not standards["rules"].get(w["rule"], {}).get("waivable"):
            problems.append(Violation("WAIVER", where, f"{w['rule']} cannot be waived"))
        elif not isinstance(w["approved_by"], list) or len(set(w["approved_by"])) < 2:
            problems.append(Violation("WAIVER", where, "needs two different approvers"))
        elif not isinstance(w["expires"], dt.date):
            problems.append(Violation("WAIVER", where, "expires must be a YYYY-MM-DD date"))
        elif w["expires"] < today:
            problems.append(Violation("WAIVER", where, f"expired on {w['expires']}"))
        else:
            usable[(w["rule"], w["address"])] = w["id"]
    return usable, problems


def evaluate(document: dict, standards: dict, waivers: list[dict], environment: str, today: dt.date) -> list[Violation]:
    if set(RULES) != set(standards["rules"]):
        raise ValueError("rules in data_standards.yaml and plan_policy.py do not match")
    plan = Plan(document, standards, environment)
    usable, results = usable_waivers(waivers, standards, today)
    for rule, check in RULES.items():
        results += [Violation(rule, a, m, usable.get((rule, a))) for a, m in check(plan)]
    return results


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--plan", type=Path, required=True)
    parser.add_argument("--environment", required=True)
    parser.add_argument("--standards", type=Path, default=INFRA / "standards" / "data_standards.yaml")
    parser.add_argument("--waivers", type=Path, default=INFRA / "standards" / "waivers.yaml")
    parser.add_argument("--evidence", type=Path, help="write a JSON evidence record for the change ticket")
    parser.add_argument("--today", type=dt.date.fromisoformat, default=dt.date.today())
    args = parser.parse_args(argv)

    try:
        document = json.loads(args.plan.read_text(encoding="utf-8"))
        standards = yaml.safe_load(args.standards.read_text(encoding="utf-8"))
        waivers = yaml.safe_load(args.waivers.read_text(encoding="utf-8")).get("waivers") or []
        results = evaluate(document, standards, waivers, args.environment, args.today)
    except (OSError, ValueError, yaml.YAMLError) as error:
        print(f"plan_policy: {error}", file=sys.stderr)
        return 2

    blocking = [v for v in results if not v.waiver]
    for v in results:
        print(f"[{v.rule}] {v.address}: {v.message}" + (f" (waived by {v.waiver})" if v.waiver else ""))
    print(f"plan_policy: {len(blocking)} blocking, {len(results) - len(blocking)} waived, {len(RULES)} rules checked")

    if args.evidence:
        record = {
            "environment": args.environment,
            "date": args.today.isoformat(),
            "standards_version": standards["version"],
            "resources_checked": len(document["resource_changes"]),
            "result": "fail" if blocking else "pass",
            "violations": [asdict(v) for v in results],
        }
        args.evidence.write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    return 1 if blocking else 0


if __name__ == "__main__":
    sys.exit(main())
