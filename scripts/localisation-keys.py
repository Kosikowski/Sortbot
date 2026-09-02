#!/usr/bin/env python3
"""Extract the localisation keys a module's Swift sources actually ask for.

The keys are the English source strings, with Swift interpolations rewritten to
the format specifiers Foundation will look up. Nothing else knows this mapping,
so `check` below is what stops the catalogs drifting away from the code: a
missing key fails loudly here rather than quietly rendering as itself on screen.
"""

from __future__ import annotations

import pathlib
import plistlib
import re
import sys

# Call sites that take a localisation key as their first string argument.
CALL_PATTERNS = [
    re.compile(r'\blocalised\(\s*\n?\s*"((?:[^"\\]|\\.)*)"', re.S),
    re.compile(
        r'\b(?:Text|Button|Label|Toggle|Section|Picker|TextField|DisclosureGroup)'
        r'\(\s*module:\s*"((?:[^"\\]|\\.)*)"',
        re.S,
    ),
]

# The interpolations that carry a number. Listed exactly rather than guessed by
# substring: `folders` is an Int in one file and an already-translated String in
# another, and matching on the name alone gets one of them wrong.
INTEGER_EXPRESSIONS = frozenset({
    "draft.number", "entry.fileCount", "failed", "folderRules", "folders",
    "folder.ownCategoryOverrideCount", "folder.ownRuleCount",
    "group.entries.count", "hours", "hours / 24", "plan.candidateCount",
    "plan.movingCount", "plan.unsorted.count", "ready", "ready.count",
    "receipt.failures.count", "receipt.folderCount", "receipt.movedCount",
    "rawValue", "receipt.restoredCount", "restoredCount", "selected", "total",
    "viewModel.watchPolicy.learnedExceptions.count", "waiting",
})


def key_for(literal: str) -> str:
    """Rewrite Swift interpolations into Foundation format specifiers."""
    out: list[str] = []
    index = 0
    while index < len(literal):
        start = literal.find("\\(", index)
        if start == -1:
            out.append(literal[index:])
            break
        out.append(literal[index:start])

        depth = 0
        cursor = start + 1
        while cursor < len(literal):
            if literal[cursor] == "(":
                depth += 1
            elif literal[cursor] == ")":
                depth -= 1
                if depth == 0:
                    break
            cursor += 1

        expression = literal[start + 2 : cursor]
        out.append("%lld" if expression.strip() in INTEGER_EXPRESSIONS else "%@")
        index = cursor + 1
    return "".join(out)


def keys_in(sources: pathlib.Path) -> set[str]:
    found: set[str] = set()
    for path in sorted(sources.rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        for pattern in CALL_PATTERNS:
            for match in pattern.finditer(text):
                found.add(key_for(match.group(1)))
    return found


def catalog_keys(resources: pathlib.Path, language: str) -> set[str]:
    keys: set[str] = set()
    strings = resources / f"{language}.lproj" / "Localizable.strings"
    if strings.exists():
        keys |= set(re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=', strings.read_text(encoding="utf-8"), re.M))
    plural = resources / f"{language}.lproj" / "Localizable.stringsdict"
    if plural.exists():
        keys |= set(plistlib.loads(plural.read_bytes()).keys())
    return keys


# Keys some modules compose at runtime, which no extractor can see. Listed by
# prefix so they are not reported as unused; they have their own tests, which
# assert every one of them resolves.
COMPOSED_PREFIXES = {"TidyDomain": ("category.",)}


def module_paths(module: str) -> tuple[pathlib.Path, pathlib.Path]:
    root = pathlib.Path("Modules") / module / "Sources" / module
    return root, root / "Resources"


def main() -> int:
    command, modules = sys.argv[1], sys.argv[2:]
    failures = 0

    for module in modules:
        sources, resources = module_paths(module)
        used = keys_in(sources)

        if command == "list":
            for key in sorted(used):
                print(key)
            continue

        for language in ("en", "pl"):
            missing = used - catalog_keys(resources, language)
            for key in sorted(missing):
                print(f"{module} [{language}] missing: {key}")
                failures += 1

        composed = COMPOSED_PREFIXES.get(module, ())
        unused = {
            key
            for key in catalog_keys(resources, "en") - used
            if not key.startswith(composed)
        }
        for key in sorted(unused):
            print(f"{module} [en] unused: {key}")
            failures += 1

    if command == "check":
        print("localisation catalogs match the code" if failures == 0 else f"{failures} problems")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
