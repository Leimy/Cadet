"""Check GNATprove's per-unit reports for the single-actor kernel."""
import json
from pathlib import Path

# Imported AArch64 entry points have SPARK specifications only. Keep this
# exception local to their declarations, never the callers or a whole unit.
ASSEMBLY = {"Machine.Fresh_Memory", "Machine.Seal_Image", "Machine.Wake"}


def check(unit, report):
    if report["progress"] != "PROGRESS_PROOF" or report["stop_reason"] != "STOP_REASON_NONE":
        raise ValueError(f"incomplete proof run for {unit}")
    if report["skip_flow_proof"] or report["skip_proof"]:
        raise ValueError(f"skipped proof in {unit}")
    local = {i: entity["name"] for i, entity in report["entities"].items()
             if entity["name"].split(".")[0] == unit}
    if unit not in local.values():
        raise ValueError(f"missing package {unit}")
    for i, name in local.items():
        expected = "spec" if name in ASSEMBLY else "all"
        if report["spark"].get(i) != expected:
            raise ValueError(f"{name} needs SPARK coverage {expected}")


if __name__ == "__main__":
    folder = Path("build/native/initial/proof/gnatprove")
    for name in ("Machine", "Grants", "Regions", "Pages"):
        check(name, json.loads((folder / (name.lower() + ".spark")).read_text()))
    print("PASS privileged SPARK coverage with only the three assembly imports exempt")
