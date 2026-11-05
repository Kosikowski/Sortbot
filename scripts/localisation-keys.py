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

import json
import pathlib
import plistlib
import re
import sys

# Every language the app ships in. Each one must carry every key.
LANGUAGES = ("en", "pl", "de", "fr", "es", "it", "pt-BR", "nl", "sv", "tr", "ja", "ko", "zh-Hans", "zh-Hant")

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

# The app target's own call sites. It is the one place a bare SwiftUI
# initialiser is correct — `Bundle.main` is its catalog — so it needs a
# different set from the packages, where a bare one silently reads the app's
# bundle and renders the key.
APP_CALL_SITES = re.compile(
    r'\b(?:String\(\s*localized:|'
    r'(?:Text|Button|Label|Toggle|Section|Picker|TextField|DisclosureGroup)'
    r'\()'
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
    ("AppDelegate.swift", "file.lastPathComponent"): TEXT,
    ("FileSystemMover.swift", "url.lastPathComponent"): TEXT,
    ("FileSystemMover.swift", "blocker"): TEXT,
    ("FileSystemMover.swift", "because"): TEXT,
    ("FileSystemMover.swift", "original.lastPathComponent"): TEXT,
    ("FileSystemMover.swift", "copy.deletingLastPathComponent().lastPathComponent"): TEXT,
    ("FileSystemMover.swift", "original.deletingLastPathComponent().lastPathComponent"): TEXT,
    ("UndoWording.swift", "receipt.restoredCount"): INTEGER,
    ("UndoWording.swift", "receipt.attemptedCount"): INTEGER,
    ("UndoWording.swift", "files"): TEXT,
    ("UndoWording.swift", "folderName"): TEXT,
    ("UndoWording.swift", "name"): TEXT,
    ("UndoWording.swift", "failure.reason"): TEXT,
    ("UndoWording.swift", "more"): INTEGER,
    ("SettingsView.swift", "folder.displayName"): TEXT,
    ("SettingsView.swift", "path"): TEXT,
    ("SettingsView.swift", "pattern"): TEXT,
    ("HistoryView.swift", "entry.folderName"): TEXT,
    ("FileSystemScanner.swift", "Self.listing(entries)"): TEXT,
    ("FileSystemScanner.swift", "url.lastPathComponent"): TEXT,
    ("RuleSuggesting.swift", "Self.languageName(languageCode)"): TEXT,
    ("LoginItemService.swift", "rawValue"): INTEGER,
    ("ReminderScheduler.swift", "folderName"): TEXT,
    ("FailureMessage.swift", "url.lastPathComponent"): TEXT,
    ("FailureMessage.swift", "name"): TEXT,
    ("MainViewModel.swift", "first.lastPathComponent"): TEXT,
    ("ClassicWindowContent.swift", "folderName"): TEXT,
    ("UnlockSettingsSection.swift", "remaining"): INTEGER,
    ("UnlockView.swift", "TidyAccess.freeTidies"): INTEGER,
    ("UnlockView.swift", "price"): TEXT,
    ("HistoryViewModel.swift", "FailureMessage.text(for: error)"): TEXT,
    ("MainViewModel.swift", "FailureMessage.text(for: error)"): TEXT,
    ("PreviewView.swift", "destination"): TEXT,
    ("PreviewView.swift", "moving"): INTEGER,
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
    ("SettingsView.swift", "rule.destinationSubpath"): TEXT,
    ("SettingsView.swift", "ruleName"): TEXT,
    ("RuleNavigation.swift", "rule.name"): TEXT,
    ("SettingsViewModel.swift", "rule.name"): TEXT,
    ("FolderProfileViewModel.swift", "rule.name"): TEXT,
    ("RuleNavigation.swift", "name"): TEXT,
    ("RuleSeed.swift", "names"): TEXT,
    ("RuleSeed.swift", "listed"): TEXT,
    ("PlanDigest.swift", "$0"): TEXT,
    ("SkipWording.swift", "moment"): TEXT,
                    ("RuleEditorViewModel.swift", "date"): TEXT,
    ("RuleEditorViewModel.swift", "folder"): TEXT,
    ("RuleEditorViewModel.swift", "draft.fileKind.pluralLabel"): TEXT,
    ("RuleEditorViewModel.swift", "files"): TEXT,
    ("RuleEditorViewModel.swift", "alternatives"): TEXT,
    ("RuleEditorView.swift", "target"): TEXT,
    ("RuleEditorViewModel.swift", "shown"): TEXT,
    ("RuleEditorViewModel.swift", "more"): INTEGER,
    ("RuleEditorViewModel.swift", "describe(destinationStyle)"): TEXT,
    ("MainViewModel.swift", "folder.displayName"): TEXT,
    ("MainViewModel.swift", "name"): TEXT,
    ("MainViewModel.swift", "applied"): INTEGER,
    ("MainViewModel.swift", "listed"): INTEGER,
    ("FolderProfileViewModel.swift", "applied"): INTEGER,
    ("FolderProfileViewModel.swift", "listed"): INTEGER,
    ("RuleEditorViewModel.swift", "name"): TEXT,
    ("RuleEditorViewModel.swift", "listed"): TEXT,
    ("SettingsViewModel.swift", "applied"): INTEGER,
    ("SettingsViewModel.swift", "listed"): INTEGER,
    ("SettingsViewModel.swift", "folderList"): TEXT,
    ("SettingsView.swift", "rule.name"): TEXT,
    ("MainViewModel.swift", "folders"): INTEGER,
    ("MainViewModel.swift", "plan.movingCount"): INTEGER,
    ("MainViewModel.swift", "selected"): INTEGER,
    ("MainViewModel.swift", "total"): INTEGER,
    ("MenuBarViewModel.swift", "files"): TEXT,
    ("MenuBarViewModel.swift", "ready"): INTEGER,
    ("MenuBarViewModel.swift", "ready[0].displayName"): TEXT,
    ("MenuBarContentView.swift", "folder.displayName"): TEXT,
    ("WorkbenchLazyLists.swift", "title"): TEXT,
    ("MenuBarViewModel.swift", "total"): INTEGER,
    ("MenuBarViewModel.swift", "waiting"): INTEGER,
    ("FolderProfileViewModel.swift", "FailureMessage.text(for: error)"): TEXT,
    ("FolderProfileViewModel.swift", "displayName"): TEXT,
    ("FolderProfileViewModel.swift", "example"): TEXT,
    ("FolderProfileViewModel.swift", "names[index]"): TEXT,
    ("FolderProfileViewModel.swift", "own"): TEXT,
    ("FolderProfileViewModel.swift", "symbols[index]"): TEXT,
    ("FolderProfileViewModel.swift", "time"): TEXT,
    ("RuleEditorViewModel.swift", "FailureMessage.text(for: error)"): TEXT,
    ("RuleEditorViewModel.swift", "describe(renameStyle)"): TEXT,
    ("RuleEditorViewModel.swift", "describe(draft.dateField)"): TEXT,
    ("RuleEditorViewModel.swift", "draft.number"): INTEGER,
    ("RuleEditorViewModel.swift", "draft.text"): TEXT,
    ("RuleEditorViewModel.swift", "folderName"): TEXT,
    ("RuleEditorViewModel.swift", "label"): TEXT,
    ("RuleEditorViewModel.swift", "noun"): TEXT,
    ("RuleEditorViewModel.swift", "qualifiers"): TEXT,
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
    ("SettingsView.swift", "folder.ownRuleOverrideCount"): INTEGER,
    ("SettingsView.swift", "folder.ownRuleCount"): INTEGER,
    ("SettingsView.swift", "hours"): INTEGER,
    ("SettingsView.swift", "hours / 24"): INTEGER,
    ("LedgerPlanReading.swift", "named"): TEXT,
    ("LedgerPlanReading.swift", "last"): TEXT,
    ("LedgerPlanReading.swift", "rest"): TEXT,
    ("LedgerPlanReading.swift", "names.count - namedInSample"): INTEGER,
    ("LedgerPlanRows.swift", "moving"): INTEGER,
    ("LedgerPlanRows.swift", "total"): INTEGER,
    ("LedgerPlanRows.swift", "group.title"): TEXT,
    ("LedgerPlanRows.swift", "destination"): TEXT,
    ("LedgerPlanRows.swift", "title"): TEXT,
    ("LedgerPlanRows.swift", "suggestion.reading"): TEXT,
    ("LedgerPlanRows.swift", "suggestion.destination"): TEXT,
    ("LedgerPreviewView.swift", "digest.stayingCount"): INTEGER,
    ("LedgerPreviewView.swift", "digest.movingCount"): INTEGER,
    ("LedgerPreviewView.swift", "digest.folderCount"): INTEGER,
    ("LedgerPreviewView.swift", "elsewhere"): TEXT,
    ("LedgerPreviewView.swift", "folder.displayName"): TEXT,
    ("LedgerProgressViews.swift", "folderName"): TEXT,
    ("LedgerProgressViews.swift", "plan.movingCount"): INTEGER,
    ("LedgerProgressViews.swift", "plan.destinationFolderCount"): INTEGER,
    ("LedgerReceiptView.swift", "folderName"): TEXT,
    ("LedgerReceiptView.swift", "receipt.movedCount"): INTEGER,
    ("LedgerReceiptView.swift", "receipt.folderCount"): INTEGER,
    ("LedgerReceiptView.swift", "seconds"): TEXT,
    ("LedgerReceiptView.swift", "files"): TEXT,
    ("LedgerReceiptView.swift", "restoredCount"): INTEGER,
    # Before & After layout
    ("BeforeAfterPreview.swift", "elsewhere"): TEXT,
    ("BeforeAfterPreview.swift", "field.filledCount"): INTEGER,
    ("BeforeAfterPreview.swift", "field.flaggedCount"): INTEGER,
    ("BeforeAfterPreview.swift", "field.outlinedCount"): INTEGER,
    ("BeforeAfterPreview.swift", "folder.displayName"): TEXT,
    ("BeforeAfterPreview.swift", "folderName"): TEXT,
    ("BeforeAfterProgress.swift", "folderCount"): INTEGER,
    ("BeforeAfterProgress.swift", "folderName"): TEXT,
    ("BeforeAfterProgress.swift", "moving"): INTEGER,
    ("BeforeAfterReceipt.swift", "field.flaggedCount"): INTEGER,
    ("BeforeAfterReceipt.swift", "field.ghostCount"): INTEGER,
    ("BeforeAfterReceipt.swift", "field.outlinedCount"): INTEGER,
    ("BeforeAfterReceipt.swift", "filedCount"): INTEGER,
    ("BeforeAfterReceipt.swift", "fileText"): TEXT,
    ("BeforeAfterReceipt.swift", "folder.displayName"): TEXT,
    ("BeforeAfterReceipt.swift", "folderCount"): INTEGER,
    ("BeforeAfterReceipt.swift", "folderText"): TEXT,
    ("BeforeAfterReceipt.swift", "receipt.folderCount"): INTEGER,
    ("BeforeAfterReceipt.swift", "receipt.movedCount"): INTEGER,
    ("BeforeAfterReceipt.swift", "restoredCount"): INTEGER,
    ("BeforeAfterReceipt.swift", "seconds"): TEXT,
    ("BeforeAfterReceipt.swift", "stayedCount"): INTEGER,
    ("BeforeAfterTreeRows.swift", "count"): INTEGER,
    ("BeforeAfterTreeRows.swift", "earlierName"): TEXT,
    ("BeforeAfterTreeRows.swift", "folder.name"): TEXT,
    ("BeforeAfterTreeRows.swift", "hidden"): INTEGER,
    ("BeforeAfterTreeRows.swift", "moving"): INTEGER,
    ("BeforeAfterTreeRows.swift", "original"): TEXT,
    ("BeforeAfterTreeRows.swift", "period.name"): TEXT,
    ("BeforeAfterTreeRows.swift", "resolutionName"): TEXT,
    ("BeforeAfterTreeRows.swift", "suggestion.destination"): TEXT,
    ("BeforeAfterTreeRows.swift", "takenIn"): TEXT,
    ("BeforeAfterTreeRows.swift", "total"): INTEGER,
    ("ClashComparisonView.swift", "entry.intendedName"): TEXT,
    ("ClashComparisonView.swift", "folder"): TEXT,
    ("ClashComparisonView.swift", "pages"): INTEGER,
    ("WorkbenchOutline.swift", "moving"): INTEGER,
    ("WorkbenchOutline.swift", "total"): INTEGER,
    ("WorkbenchPlanDetail.swift", "reason"): TEXT,
    ("WorkbenchPlanDetail.swift", "landing"): TEXT,
    ("WorkbenchPlanDetail.swift", "moving"): INTEGER,
    ("WorkbenchPlanDetail.swift", "total"): INTEGER,
    ("WorkbenchPlanDetail.swift", "folders"): INTEGER,
    ("WorkbenchPlanDetail.swift", "destination"): TEXT,
    ("WorkbenchPlanDetail.swift", "suggestion.reading"): TEXT,
    ("WorkbenchPlanDetail.swift", "suggestion.destination"): TEXT,
    ("WorkbenchPlanPieces.swift", "suggestion.reading"): TEXT,
    ("WorkbenchPlanPieces.swift", "suggestion.destination"): TEXT,
    ("WorkbenchPlanSidebar.swift", "items"): INTEGER,
    ("WorkbenchPlanSidebar.swift", "elsewhere"): TEXT,
    ("WorkbenchPlanSidebar.swift", "folderName"): TEXT,
    ("WorkbenchProgress.swift", "folderName"): TEXT,
    ("WorkbenchProgress.swift", "moving"): INTEGER,
    ("WorkbenchProgress.swift", "files"): INTEGER,
    ("WorkbenchProgress.swift", "folders"): INTEGER,
    ("WorkbenchReceipt.swift", "receipt.movedCount"): INTEGER,
    ("WorkbenchReceipt.swift", "receipt.folderCount"): INTEGER,
    ("WorkbenchReceipt.swift", "restoredCount"): INTEGER,
    ("WorkbenchReceipt.swift", "files"): TEXT,
    ("WorkbenchReceipt.swift", "folder"): TEXT,
    ("WorkbenchReceipt.swift", "folderName"): TEXT,
    ("WorkbenchReceipt.swift", "fileText"): TEXT,
    ("WorkbenchReceipt.swift", "folderText"): TEXT,
    ("WorkbenchReceipt.swift", "seconds"): TEXT,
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


# `"\u{2019}"` is the character, not the spelling of it: a key extracted with
# the escape left in matches no catalog entry, and the mismatch reads as a
# missing translation for a string that is perfectly well translated.
UNICODE_ESCAPE = re.compile(r"\\u\{([0-9A-Fa-f]+)\}")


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
            unicode = UNICODE_ESCAPE.match(text, index)
            if unicode:
                piece.append(chr(int(unicode.group(1), 16)))
                index = unicode.end()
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


def call_sites_for(module: str) -> re.Pattern[str]:
    """Which call sites say a localised string in this module."""
    return APP_CALL_SITES if module == "Sortbot" else CALL_SITES


def keys_in(
    sources: pathlib.Path,
    calls: re.Pattern[str] = CALL_SITES
) -> tuple[set[str], list[str]]:
    """Extract the keys used under `sources`, plus any extraction problems."""
    found: set[str] = set()
    problems: list[str] = []
    for path in sorted(sources.rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        for match in calls.finditer(text):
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


def catalog_keys(resources: pathlib.Path, language: str, table: str = "Localizable") -> set[str]:
    keys: set[str] = set()
    # A String Catalog, which is what the app target carries. A key counts only
    # where it has that language: an entry listing "en" alone is exactly the
    # gap this gate exists to find.
    catalog = resources / f"{table}.xcstrings"
    if catalog.exists():
        strings_json = json.loads(catalog.read_text(encoding="utf-8"))
        keys |= {
            key.replace("\\", "\\\\").replace('"', '\\"')
            for key, entry in strings_json.get("strings", {}).items()
            if language in (entry.get("localizations") or {})
        }
    strings = resources / f"{language}.lproj" / f"{table}.strings"
    if strings.exists():
        keys |= set(re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=', strings.read_text(encoding="utf-8"), re.M))
    plural = resources / f"{language}.lproj" / f"{table}.stringsdict"
    if plural.exists():
        keys |= set(plistlib.loads(plural.read_bytes()).keys())
    return keys


# Keys some modules compose at runtime, which no extractor can see. Listed by
# prefix so they are not reported as unused; they have their own tests, which
# assert every one of them resolves.
COMPOSED_PREFIXES = {"TidyDomain": ("category.", "example.")}

# Strings declared to App Intents rather than said by code: intent and entity
# titles, the description, the parameter, the error the intent throws, and the
# spoken phrases (which have a table of their own; see PHRASE_TABLE). They are typed literals — `LocalizedStringResource` in property
# declarations, enum cases and initialiser arguments — which the call-site
# extractor above cannot see. So in a file that imports AppIntents every string
# literal is taken to be one, and the few that are not text anyone reads are
# named here instead.
#
# It used to be the other way round: a hand-kept list of the keys, which a new
# intent string could simply be left off, invisible to the whole gate.
NOT_DECLARED_TEXT = {
    "wand.and.sparkles",
    "SortbotShowMainWindow",
}

# App Shortcut phrases are looked up somewhere else again. App Intents writes
# each one as a template, its interpolations spelled `${applicationName}` and
# `${parameter}` ("Tidy ${folder} with ${applicationName}", as the built app's
# Metadata.appintents/extract.actionsdata shows), and reads its translation
# from the AppShortcuts table. A phrase translated in Localizable, under the
# "%@" key the rest of an intent's text would have, is never read: the Polish
# phrases sat there unused while Shortcuts showed the English ones.
#
# Every phrase has to name the app — the build refuses one that does not — and
# nothing else an intent says does, which is how a phrase is told apart.
PHRASE_TABLE = "AppShortcuts"
APPLICATION_NAME = ".applicationName"
PHRASE_PARAMETER = re.compile(r"\\\.\$(\w+)")


def phrase_key(parts: list[tuple[str, str]]) -> tuple[str | None, list[str]]:
    """The AppShortcuts key for a literal that is a phrase, or None for one that is not.

    Returns (key, problems). An interpolation that is neither the app's name
    nor a parameter (`\\.$folder`) is reported: there is no telling how App
    Intents would spell it.
    """
    if ("interpolation", APPLICATION_NAME) not in parts:
        return None, []
    out: list[str] = []
    problems: list[str] = []
    for kind, value in parts:
        if kind == "text":
            out.append(value)
        elif value == APPLICATION_NAME:
            out.append("${applicationName}")
        elif parameter := PHRASE_PARAMETER.fullmatch(value):
            out.append("${" + parameter.group(1) + "}")
        else:
            problems.append(f"phrase interpolation {value!r} is neither the app's name nor a parameter")
    return "".join(out), problems


def swift_literals(text: str) -> tuple[list[list[tuple[str, str]]], list[str]]:
    """Every string literal in Swift source, outside comments, as parts."""
    literals: list[list[tuple[str, str]]] = []
    problems: list[str] = []
    index = 0
    while index < len(text):
        if text.startswith("//", index):
            newline = text.find("\n", index)
            index = len(text) if newline < 0 else newline
            continue
        if text.startswith("/*", index):
            close = text.find("*/", index + 2)
            index = len(text) if close < 0 else close + 2
            continue
        if text.startswith('"""', index):
            close = text.find('"""', index + 3)
            if close < 0:
                problems.append(f"multi-line literal opened at offset {index} never closes")
                break
            literals.append([("text", multiline_text(text[index + 3 : close]))])
            index = close + 3
            continue
        if text[index] == '"':
            try:
                parts, index = parse_literal(text, index)
            except UnterminatedLiteral as error:
                problems.append(str(error))
                break
            literals.append(parts)
            continue
        index += 1
    return literals, problems


def multiline_text(body: str) -> str:
    """A triple-quoted literal's value: indentation stripped, backslash continuations joined."""
    lines = body.split("\n")[1:]
    closing_indent = lines[-1] if lines and not lines[-1].strip() else ""
    content = [line[len(closing_indent):] for line in lines[:-1]]
    return "\n".join(content).replace("\\\n", "")


def declared_keys(sources: pathlib.Path) -> tuple[set[str], set[str], list[str]]:
    """The keys App Intents declare in the app target.

    Returns (Localizable keys, AppShortcuts phrase keys, problems).
    """
    found: set[str] = set()
    phrases: set[str] = set()
    problems: list[str] = []
    for path in sorted(sources.rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        if not re.search(r"^\s*(?:\w+\s+)?import AppIntents\b", text, re.M):
            continue
        literals, literal_problems = swift_literals(text)
        problems.extend(f"{path.name}: {problem}" for problem in literal_problems)
        for parts in literals:
            phrase, phrase_problems = phrase_key(parts)
            if phrase is not None:
                problems.extend(f"{path.name}: {problem}" for problem in phrase_problems)
                if not phrase_problems:
                    phrases.add(phrase)
                continue
            # An intent interpolates text, never a number to be formatted.
            key = "".join(value if kind == "text" else "%@" for kind, value in parts)
            if key.replace("%@", "").strip() and key not in NOT_DECLARED_TEXT:
                found.add(key)
    return found, phrases, problems


def module_paths(module: str) -> tuple[pathlib.Path, pathlib.Path]:
    # The app target is not under Modules/ and keeps the .xcstrings it had.
    if module == "Sortbot":
        return pathlib.Path("Sources/Sortbot"), pathlib.Path("Resources")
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
        used, problems = keys_in(sources, calls=call_sites_for(module))
        phrases: set[str] = set()
        if module == "Sortbot":
            declared, phrases, declaration_problems = declared_keys(sources)
            used |= declared
            problems += declaration_problems

        for problem in problems:
            print(f"{module} {problem}", file=sys.stderr)
            failures += 1

        if command == "list":
            for key in sorted(used):
                print(key)
            for key in sorted(phrases):
                print(f"{PHRASE_TABLE}: {key}")
            continue

        # An incomplete extraction makes the comparison below meaningless —
        # every verdict would be suspect — so report only the problems.
        if problems:
            continue

        for table, wanted in (("Localizable", used), (PHRASE_TABLE, phrases)):
            where = "" if table == "Localizable" else f" from {table}"
            for language in LANGUAGES:
                missing = wanted - catalog_keys(resources, language, table)
                for key in sorted(missing):
                    print(f"{module} [{language}] missing{where}: {key}", file=sys.stderr)
                    failures += 1

            composed = COMPOSED_PREFIXES.get(module, ()) if table == "Localizable" else ()
            unused = {
                key
                for key in catalog_keys(resources, "en", table) - wanted
                if not key.startswith(composed)
            }
            for key in sorted(unused):
                print(f"{module} [en] unused{where}: {key}", file=sys.stderr)
                failures += 1

    if command == "check":
        print("localisation catalogs match the code" if failures == 0 else f"{failures} problems")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
