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

# Whether an interpolation formats as a number or as text decides the key —
# "%lld files" or "%@ files" — and getting it wrong is not cosmetic: a String
# formatted through %lld prints a pointer.
#
# There is no type information here, so anything the `.count` rule does not
# cover has to be classified by hand, and an expression in neither set is
# reported rather than guessed. Guessing is what put `folders` — an Int in one
# file, an already-translated String in another — into the wrong one.
INTEGER_EXPRESSIONS = frozenset({
    "draft.number", "failed", "folderRules", "folders", "hours", "hours / 24",
    "rawValue", "ready", "restoredCount", "selected", "total", "waiting",
    "entry.fileCount", "folder.ownCategoryOverrideCount",
    "folder.ownRuleCount", "plan.candidateCount", "plan.movingCount",
    "receipt.folderCount", "receipt.movedCount", "receipt.restoredCount",
})

TEXT_EXPRESSIONS = frozenset({
    "Self.describe(renameStyle)", "Self.languageName(languageCode)",
    "describe(draft.dateField)", "displayName", "draft.text",
    "error.localizedDescription", "fileText", "files", "folder.displayName",
    "folderName", "folderText", "group.destinationDirectory", "move",
    "names[index]", "own", "ready[0].displayName", "rules", "seconds",
    "subject", "suggestion.destination", "suggestion.reading",
    "symbols[index]", "target.isEmpty ?", "time", "url.lastPathComponent",
    "when",
})

# Expressions nobody has classified, collected so they can be reported.
UNCLASSIFIED: set[str] = set()


def is_integer(expression: str) -> bool | None:
    """True for a number, False for text, None when nobody has said which."""
    if expression.endswith(".count") or expression in INTEGER_EXPRESSIONS:
        return True
    if expression in TEXT_EXPRESSIONS:
        return False
    return None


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

        expression = literal[start + 2 : cursor].strip()
        integer = is_integer(expression)
        if integer is None:
            UNCLASSIFIED.add(expression)
        out.append("%lld" if integer else "%@")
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
        UNCLASSIFIED.clear()
        used = keys_in(sources)

        for expression in sorted(UNCLASSIFIED):
            print(
                f"{module} unclassified interpolation: {expression!r} — add it to "
                "INTEGER_EXPRESSIONS or TEXT_EXPRESSIONS"
            )
            failures += 1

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
