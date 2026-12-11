#!/usr/bin/env python3
"""Fails when a module depends on something it is not allowed to.

The layering rule is "dependencies point inward only", and it has been broken
twice by the same mistake: a *port* — the thing a layer needs — declared in the
module that happens to implement it, so the module needing it had to depend
outward to name the protocol. Both times it went unnoticed because the code
built and every test passed; the only symptom was a package manifest nobody
re-read.

Run from the repository root:  python3 scripts/check-layering.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

MODULES = Path("Modules")

# Which layer each module belongs to, and what a layer may depend on. Inner
# layers know nothing of outer ones; two modules in the same outer layer must
# not depend on each other, because that is how a shared port ends up living in
# whichever of them was written first.
LAYER_OF = {
    "TidyDomain": "domain",
    "TidyApplication": "application",
    "TidyFileSystem": "infrastructure",
    "TidyIntelligence": "infrastructure",
    "TidyLoginItem": "infrastructure",
    "TidyNotifications": "infrastructure",
    "TidyWatch": "infrastructure",
    "TidyPersistence": "data",
    "TidyUI": "presentation",
    "TidyWorkflow": "composition",
}

MAY_DEPEND_ON = {
    "domain": set(),
    "application": {"domain"},
    "infrastructure": {"domain", "application"},
    "data": {"domain", "application"},
    "presentation": {"domain", "application"},
    # Composes the layers below into the workflow the window drives, so it may
    # name any of them; nothing depends on it but the app.
    "composition": {"domain", "application", "infrastructure", "data", "presentation"},
}

DEPENDENCY = re.compile(r'\.package\(path:\s*"\.\./([A-Za-z]+)"')


def dependencies(module: str) -> list[str]:
    manifest = (MODULES / module / "Package.swift").read_text()
    return DEPENDENCY.findall(manifest)


def problems() -> list[str]:
    found: list[str] = []
    for module, layer in sorted(LAYER_OF.items()):
        allowed = MAY_DEPEND_ON[layer]
        for dependency in dependencies(module):
            if dependency not in LAYER_OF:
                found.append(f"{module} depends on unknown module {dependency}")
                continue
            target = LAYER_OF[dependency]
            if target not in allowed:
                found.append(
                    f"{module} ({layer}) depends on {dependency} ({target}) — "
                    f"{layer} may depend only on {', '.join(sorted(allowed)) or 'nothing'}. "
                    "If it needs a protocol from there, that protocol is a port "
                    "and belongs in the layer that needs it."
                )
    return found


def self_test() -> None:
    """The rules themselves, checked — a table nobody exercises is a comment."""
    assert MAY_DEPEND_ON["domain"] == set(), "the domain depends on nothing"
    assert "infrastructure" not in MAY_DEPEND_ON["presentation"]
    assert "infrastructure" not in MAY_DEPEND_ON["data"]
    assert "data" not in MAY_DEPEND_ON["infrastructure"]
    assert set(LAYER_OF.values()) <= set(MAY_DEPEND_ON), "every layer has a rule"
    assert all((MODULES / module).is_dir() for module in LAYER_OF), (
        "every module in the table exists"
    )
    listed = {path.name for path in MODULES.iterdir() if (path / "Package.swift").exists()}
    assert listed == set(LAYER_OF), f"unlisted modules: {listed ^ set(LAYER_OF)}"


def main() -> int:
    self_test()
    found = problems()
    for problem in found:
        print(problem)
    if found:
        print(f"{len(found)} layering problems")
        return 1
    print("module dependencies point inward only")
    return 0


if __name__ == "__main__":
    sys.exit(main())
