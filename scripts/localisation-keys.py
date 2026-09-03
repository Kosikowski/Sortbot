#!/usr/bin/env python3
"""Extract the localisation keys a module's Swift sources actually ask for.

The keys are the English source strings, with Swift interpolations rewritten to
the format specifiers Foundation will look up. Nothing else knows this mapping,
so `check` below is what stops the catalogs drifting away from the code: a
missing key fails loudly here rather than quietly rendering as itself on screen.

Diagnostics go to stderr so `list` output stays machine-readable; both commands
exit non-zero when extraction is incomplete or the catalogs disagree.
"""

from __future__ import annotations

import pathlib
import plistlib
import re
import sys

# Call sites that take a localisation key as their first string argument. The
# match ends at the literal's opening quote; parse_literal takes it from there,
# because a regex cannot capture a literal whose interpolation nests another
# string ("\(a.isEmpty ? "b" : a)").
CALL_SITES = re.compile(
    r'\b(?:localised\(|'
    r'(?:Text|Button|Label|Toggle|Section|Picker|TextField|DisclosureGroup)'
    r"\(\s*module:)"
    r'\s*"'
)

INTEGER, TEXT = True, False

# Whether an interpolation formats as a number or as text decides the key —
# "%lld files" or "%@ files" — and getting it wrong is not cosmetic: a String
# formatted through %lld prints a pointer.
#
# There is no type information here, so classification is by hand, per call
# site: the same name can be an Int in one file and an already-translated
# String in another, which is exactly the mistake a global table once made.
# An expression not listed for its file (and not covered by the `.count`
# rule) is reported rather than guessed, and no key is emitted for it.
CLASSIFIED: dict[tuple[str, str], bool] = {
    ("FileSystemMover.swift", "url.lastPathComponent"): TEXT,
    ("FileSystemScanner.swift", "Self.listing(entries)"): TEXT,
    ("FileSystemScanner.swift", "url.lastPathComponent"): TEXT,
    ("FileSystemMover.swift", "original.lastPathComponent"): TEXT,
    ("FileSystemMover.swift", "strandedAt.lastPathComponent"): TEXT,
    ("RuleSuggesting.swift", "Self.languageName(languageCode)"): TEXT,
    ("LoginItemService.swift", "rawValue"): INTEGER,
    ("ReminderScheduler.swift", "folderName"): TEXT,
    ("FailureMessage.swift", "url.lastPathComponent"): TEXT,
    ("HistoryViewModel.swift", "FailureMessage.text(for: error)"): TEXT,
    ("MainViewModel.swift", "FailureMessage.text(for: error)"): TEXT,
    ("PreviewView.swift", "destination"): TEXT,
    ("PreviewView.swift", "folders"): INTEGER,
    ("PreviewView.swift", "group.title"): TEXT,
    ("PreviewView.swift", "directory"): TEXT,
    ("PreviewView.swift", "elsewhere"): TEXT,
    ("PreviewView.swift", "listing(names)"): TEXT,
    ("PreviewView.swift", "named"): TEXT,
    ("PreviewView.swift", "rest"): TEXT,
    ("PreviewView.swift", "names.count - namedUnreadableLimit"): INTEGER,
    ("PreviewView.swift", "name"): TEXT,
    ("RuleEditorView.swift", "folderName"): TEXT,
    ("SettingsView.swift", "SettingsViewModel.datedFolderExample()"): TEXT,
    ("HistoryViewModel.swift", "failed"): INTEGER,
    ("HistoryViewModel.swift", "files"): TEXT,
    ("HistoryViewModel.swift", "receipt.restoredCount"): INTEGER,
    ("MainViewModel.swift", "folder.displayName"): TEXT,
    ("MainViewModel.swift", "folderRules"): INTEGER,
    ("MainViewModel.swift", "folders"): INTEGER,
    ("MainViewModel.swift", "plan.movingCount"): INTEGER,
    ("MainViewModel.swift", "rules"): TEXT,
    ("MainViewModel.swift", "selected"): INTEGER,
    ("MainViewModel.swift", "total"): INTEGER,
    ("MenuBarViewModel.swift", "files"): TEXT,
    ("MenuBarViewModel.swift", "ready"): INTEGER,
    ("MenuBarViewModel.swift", "ready[0].displayName"): TEXT,
    ("MenuBarViewModel.swift", "total"): INTEGER,
    ("MenuBarViewModel.swift", "waiting"): INTEGER,
    ("FolderProfileViewModel.swift", "FailureMessage.text(for: error)"): TEXT,
    ("FolderProfileViewModel.swift", "displayName"): TEXT,
    ("FolderProfileViewModel.swift", "ownRules"): INTEGER,
    ("FolderProfileViewModel.swift", "ownCategories"): INTEGER,
    ("FolderProfileViewModel.swift", "ruleText"): TEXT,
    ("FolderProfileViewModel.swift", "categoryText"): TEXT,
    ("FolderProfileViewModel.swift", "example"): TEXT,
    ("FolderProfileViewModel.swift", "names[index]"): TEXT,
    ("FolderProfileViewModel.swift", "own"): TEXT,
    ("FolderProfileViewModel.swift", "symbols[index]"): TEXT,
    ("FolderProfileViewModel.swift", "time"): TEXT,
    ("RuleEditorViewModel.swift", "FailureMessage.text(for: error)"): TEXT,
    ("RuleEditorViewModel.swift", "Self.describe(renameStyle)"): TEXT,
    ("RuleEditorViewModel.swift", "describe(draft.dateField)"): TEXT,
    ("RuleEditorViewModel.swift", "draft.number"): INTEGER,
    ("RuleEditorViewModel.swift", "draft.text"): TEXT,
    ("RuleEditorViewModel.swift", "folderName"): TEXT,
    ("RuleEditorViewModel.swift", "move"): TEXT,
    ("RuleEditorViewModel.swift", "subject"): TEXT,
    ("RuleEditorViewModel.swift", 'target.isEmpty ? "…" : target'): TEXT,
    ("SettingsViewModel.swift", "FailureMessage.text(for: error)"): TEXT,
    ("HistoryView.swift", "entry.fileCount"): INTEGER,
    ("HistoryView.swift", "files"): TEXT,
    ("HistoryView.swift", "when"): TEXT,
    ("MainWindowView.swift", "folderName"): TEXT,
    ("MainWindowView.swift", "plan.candidateCount"): INTEGER,
    ("PreviewView.swift", "folder.displayName"): TEXT,
    ("PreviewView.swift", "group.destinationDirectory"): TEXT,
    ("PreviewView.swift", "suggestion.destination"): TEXT,
    ("PreviewView.swift", "suggestion.reading"): TEXT,
    ("ReceiptView.swift", "fileText"): TEXT,
    ("ReceiptView.swift", "folderName"): TEXT,
    ("ReceiptView.swift", "folderText"): TEXT,
    ("ReceiptView.swift", "receipt.folderCount"): INTEGER,
    ("ReceiptView.swift", "receipt.movedCount"): INTEGER,
    ("ReceiptView.swift", "restoredCount"): INTEGER,
    ("ReceiptView.swift", "seconds"): TEXT,
    ("SettingsView.swift", "folder.ownCategoryOverrideCount"): INTEGER,
    ("SettingsView.swift", "folder.ownRuleCount"): INTEGER,
    ("SettingsView.swift", "hours"): INTEGER,
    ("SettingsView.swift", "hours / 24"): INTEGER,
}


class UnterminatedLiteral(Exception):
    """A string literal never closed — a scanner bug or malformed source."""


def classify(file_name: str, expression: str) -> bool | None:
    """INTEGER, TEXT, or None when nobody has said which."""
    known = CLASSIFIED.get((file_name, expression))
    if known is not None:
        return known
    if expression.endswith(".count"):
        return INTEGER
    return None


def parse_literal(text: str, opening: int) -> tuple[list[tuple[str, str]], int]:
    """Parse the single-line string literal whose opening quote is at `opening`.

    Returns ("text", …) and ("interpolation", …) parts plus the index just past
    the closing quote. Raises UnterminatedLiteral if the literal never closes.
    """
    parts: list[tuple[str, str]] = []
    piece: list[str] = []
    index = opening + 1
    while index < len(text):
        char = text[index]
        if char == '"':
            if piece:
                parts.append(("text", "".join(piece)))
            return parts, index + 1
        if char == "\n":
            break
        if char == "\\":
            if text[index + 1 : index + 2] == "(":
                if piece:
                    parts.append(("text", "".join(piece)))
                    piece = []
                expression, index = parse_interpolation(text, index + 2)
                parts.append(("interpolation", expression))
                continue
            piece.append(text[index : index + 2])
            index += 2
            continue
        piece.append(char)
        index += 1
    raise UnterminatedLiteral(f"literal opened at offset {opening} never closes")


def parse_interpolation(text: str, start: int) -> tuple[str, int]:
    """Scan a balanced interpolation body, skipping any string literals inside."""
    depth = 1
    index = start
    while index < len(text):
        char = text[index]
        if char == '"':
            _, index = parse_literal(text, index)
            continue
        if char == "\n":
            break
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return text[start:index].strip(), index + 1
        index += 1
    raise UnterminatedLiteral(f"interpolation opened at offset {start} never closes")


def key_for(file_name: str, parts: list[tuple[str, str]]) -> tuple[str, list[str]]:
    """Build the Foundation key, or report the expressions blocking it.

    Returns (key, unclassified). A literal with any unclassified interpolation
    yields no key at all — guessing a specifier would fabricate a key the
    catalogs must never carry.
    """
    out: list[str] = []
    unclassified: list[str] = []
    for kind, value in parts:
        if kind == "text":
            out.append(value)
            continue
        integer = classify(file_name, value)
        if integer is None:
            unclassified.append(value)
        else:
            out.append("%lld" if integer else "%@")
    return "".join(out), unclassified


def keys_in(sources: pathlib.Path) -> tuple[set[str], list[str]]:
    """Extract the keys used under `sources`, plus any extraction problems."""
    found: set[str] = set()
    problems: list[str] = []
    for path in sorted(sources.rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        for match in CALL_SITES.finditer(text):
            try:
                parts, _ = parse_literal(text, match.end() - 1)
            except UnterminatedLiteral as error:
                problems.append(f"{path.name}: {error}")
                continue
            key, unclassified = key_for(path.name, parts)
            if unclassified:
                problems.extend(
                    f"{path.name}: unclassified interpolation {expression!r} — "
                    "add it to CLASSIFIED"
                    for expression in unclassified
                )
            else:
                found.add(key)
    return found, problems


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
COMPOSED_PREFIXES = {"TidyDomain": ("category.", "example.")}


def module_paths(module: str) -> tuple[pathlib.Path, pathlib.Path]:
    root = pathlib.Path("Modules") / module / "Sources" / module
    return root, root / "Resources"


def main() -> int:
    if len(sys.argv) < 3 or sys.argv[1] not in ("list", "check"):
        print(f"usage: {sys.argv[0]} list|check module...", file=sys.stderr)
        return 2
    command, modules = sys.argv[1], sys.argv[2:]
    failures = 0

    for module in modules:
        sources, resources = module_paths(module)
        used, problems = keys_in(sources)

        for problem in problems:
            print(f"{module} {problem}", file=sys.stderr)
            failures += 1

        if command == "list":
            for key in sorted(used):
                print(key)
            continue

        # An incomplete extraction makes the comparison below meaningless —
        # every verdict would be suspect — so report only the problems.
        if problems:
            continue

        for language in ("en", "pl"):
            missing = used - catalog_keys(resources, language)
            for key in sorted(missing):
                print(f"{module} [{language}] missing: {key}", file=sys.stderr)
                failures += 1

        composed = COMPOSED_PREFIXES.get(module, ())
        unused = {
            key
            for key in catalog_keys(resources, "en") - used
            if not key.startswith(composed)
        }
        for key in sorted(unused):
            print(f"{module} [en] unused: {key}", file=sys.stderr)
            failures += 1

    if command == "check":
        print("localisation catalogs match the code" if failures == 0 else f"{failures} problems")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
