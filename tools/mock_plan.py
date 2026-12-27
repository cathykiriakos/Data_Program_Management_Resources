"""Extract plan documents from a verbose Terraform test run.

Lets the policy gate run on a realistic plan with mocked providers, so CI needs no accounts.

Usage: terraform test -json -verbose | python tools/mock_plan.py RUN_NAME > plan.json
"""

from __future__ import annotations

import json
import sys


def extract(lines, run_name: str) -> dict:
    for line in lines:
        message = json.loads(line)
        if message.get("@testrun") == run_name and "test_plan" in message:
            changes = message["test_plan"]["resource_changes"]
            return {"resource_changes": changes}
    raise SystemExit(f"mock_plan: no plan found for run '{run_name}'")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    json.dump(extract(sys.stdin, sys.argv[1]), sys.stdout, indent=1, sort_keys=True)
    print()
