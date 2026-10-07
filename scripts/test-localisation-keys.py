#!/usr/bin/env python3
"""Unit tests for localisation-keys.py — run: python3 scripts/test-localisation-keys.py"""

from __future__ import annotations

import importlib.util
import pathlib
import sys
import unittest

_SPEC = importlib.util.spec_from_file_location(
    "localisation_keys", pathlib.Path(__file__).with_name("localisation-keys.py")
)
keys = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(keys)


def parts_of(literal: str) -> list[tuple[str, str]]:
    text = f'"{literal}"'
    parts, end = keys.parse_literal(text, 0)
    assert end == len(text)
    return parts


class ParseLiteral(unittest.TestCase):
    def test_plain_text(self):
        self.assertEqual(parts_of("Move files"), [("text", "Move files")])

    def test_escaped_quote_stays_in_text(self):
        self.assertEqual(parts_of('say \\"hi\\"'), [("text", 'say \\"hi\\"')])

    def test_single_interpolation(self):
        self.assertEqual(
            parts_of("Moved \\(total) files"),
            [("text", "Moved "), ("interpolation", "total"), ("text", " files")],
        )

    def test_interpolation_with_nested_parentheses(self):
        self.assertEqual(
            parts_of("\\(describe(draft.dateField))"),
            [("interpolation", "describe(draft.dateField)")],
        )

    def test_interpolation_nesting_a_string_literal(self):
        self.assertEqual(
            parts_of('Move \\(subject) to \\(target.isEmpty ? "…" : target)'),
            [
                ("text", "Move "),
                ("interpolation", "subject"),
                ("text", " to "),
                ("interpolation", 'target.isEmpty ? "…" : target'),
            ],
        )

    def test_text_after_a_string_nesting_interpolation_is_kept(self):
        # The regression the old regex had: everything after the nested quote
        # was dropped, so the extracted key could not change with the string.
        self.assertEqual(
            parts_of('to \\(target.isEmpty ? "…" : target) now'),
            [
                ("text", "to "),
                ("interpolation", 'target.isEmpty ? "…" : target'),
                ("text", " now"),
            ],
        )

    def test_nested_string_containing_parentheses(self):
        self.assertEqual(
            parts_of('\\(name.isEmpty ? "(none)" : name)'),
            [("interpolation", 'name.isEmpty ? "(none)" : name')],
        )

    def test_unterminated_literal_raises(self):
        with self.assertRaises(keys.UnterminatedLiteral):
            keys.parse_literal('"never closes', 0)

    def test_literal_broken_by_newline_raises(self):
        with self.assertRaises(keys.UnterminatedLiteral):
            keys.parse_literal('"broken\nby a newline"', 0)

    def test_unterminated_interpolation_raises(self):
        with self.assertRaises(keys.UnterminatedLiteral):
            keys.parse_literal('"\\(never closes"', 0)


class Classify(unittest.TestCase):
    def test_listed_expressions_use_their_file_entry(self):
        self.assertIs(keys.classify("MainViewModel.swift", "total"), keys.INTEGER)
        self.assertIs(keys.classify("MainViewModel.swift", "name"), keys.TEXT)

    def test_a_name_listed_for_one_file_says_nothing_about_another(self):
        self.assertIsNone(keys.classify("OtherFile.swift", "total"))

    def test_count_suffix_defaults_to_integer(self):
        self.assertIs(keys.classify("Anywhere.swift", "ready.count"), keys.INTEGER)

    def test_explicit_entry_beats_the_count_rule(self):
        entry = ("Anywhere.swift", "formatted.count")
        keys.CLASSIFIED[entry] = keys.TEXT
        try:
            self.assertIs(keys.classify(*entry), keys.TEXT)
        finally:
            del keys.CLASSIFIED[entry]

    def test_unknown_expression_is_not_guessed(self):
        self.assertIsNone(keys.classify("Anywhere.swift", "mystery"))


class KeyFor(unittest.TestCase):
    def test_integer_and_text_specifiers(self):
        key, unclassified = keys.key_for(
            "MainViewModel.swift",
            [
                ("interpolation", "total"),
                ("text", " in "),
                ("interpolation", "name"),
            ],
        )
        self.assertEqual(key, "%lld in %@")
        self.assertEqual(unclassified, [])

    def test_unclassified_interpolation_yields_no_key(self):
        key, unclassified = keys.key_for(
            "Anywhere.swift",
            [("text", "Moved "), ("interpolation", "mystery"), ("text", " items")],
        )
        self.assertEqual(unclassified, ["mystery"])
        # The half-built key must never reach a catalog comparison.

    def test_every_unclassified_expression_is_reported(self):
        _, unclassified = keys.key_for(
            "Anywhere.swift",
            [("interpolation", "first"), ("interpolation", "second")],
        )
        self.assertEqual(unclassified, ["first", "second"])


class KeysIn(unittest.TestCase):
    def write(self, tmp: pathlib.Path, name: str, swift: str) -> None:
        (tmp / name).write_text(swift, encoding="utf-8")

    def test_extracts_across_call_patterns(self):
        import tempfile

        with tempfile.TemporaryDirectory() as raw:
            tmp = pathlib.Path(raw)
            self.write(
                tmp,
                "MainViewModel.swift",
                'let a = localised("Moved \\(total) files")\n'
                'let b = Text(module: "Ready")\n',
            )
            found, problems = keys.keys_in(tmp)
            self.assertEqual(found, {"Moved %lld files", "Ready"})
            self.assertEqual(problems, [])

    def test_unclassified_is_reported_not_guessed(self):
        import tempfile

        with tempfile.TemporaryDirectory() as raw:
            tmp = pathlib.Path(raw)
            self.write(tmp, "New.swift", 'let a = localised("Moved \\(entry.total) items")\n')
            found, problems = keys.keys_in(tmp)
            self.assertEqual(found, set())
            self.assertEqual(len(problems), 1)
            self.assertIn("entry.total", problems[0])
            self.assertIn("New.swift", problems[0])



class DeclaredStrings(unittest.TestCase):
    """App Intents strings are found by reading the file, not by a list."""

    def literals(self, source: str) -> list[str]:
        found, problems = keys.swift_literals(source)
        self.assertEqual(problems, [])
        return ["".join(v if k == "text" else "%@" for k, v in parts) for parts in found]

    def test_comments_are_not_strings(self):
        source = '// "not this"\n/* "nor this" */\nlet title = "This"\n'
        self.assertEqual(self.literals(source), ["This"])

    def test_multiline_literal_joins_its_continuations(self):
        source = 'let d = IntentDescription(\n    """\n    One line \\\n    and the next.\n    """\n)\n'
        self.assertEqual(self.literals(source), ["One line and the next."])

    def test_interpolations_are_text(self):
        self.assertEqual(self.literals('"Tidy \\(\\.$folder) with \\(.applicationName)"'), ["Tidy %@ with %@"])

    def test_an_intent_file_declares_every_string_it_holds(self):
        import tempfile
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "Intent.swift").write_text(
                'import AppIntents\n'
                'struct A: AppIntent {\n'
                '    static let title: LocalizedStringResource = "A new action"\n'
                '    var name = "\\(value)"\n'
                '    let image = "wand.and.sparkles"\n'
                '}\n'
            )
            (root / "Other.swift").write_text('let ignored = "Not an intent file"\n')
            found, phrases, problems = keys.declared_keys(root)
        self.assertEqual(problems, [])
        self.assertEqual(found, {"A new action"})
        self.assertEqual(phrases, set())

    def test_the_app_declares_what_its_catalog_carries(self):
        found, phrases, problems = keys.declared_keys(pathlib.Path("Sources/Sortbot"))
        self.assertEqual(problems, [])
        self.assertIn("Tidy Folder (with confirmation)", found)
        self.assertIn(
            "Opens Sortbot showing exactly what would move. Nothing is moved until you approve the plan.",
            found,
        )
        self.assertEqual(
            phrases,
            {"Tidy a folder with ${applicationName}", "Tidy ${folder} with ${applicationName}"},
        )
        self.assertNotIn("Tidy %@ with %@", found)


class Phrases(unittest.TestCase):
    """App Shortcut phrases are keyed as App Intents writes them, in their own table."""

    def test_a_phrase_is_spelled_as_app_intents_spells_it(self):
        self.assertEqual(
            keys.phrase_key(parts_of("Tidy \\(\\.$folder) with \\(.applicationName)")),
            ("Tidy ${folder} with ${applicationName}", []),
        )

    def test_text_that_does_not_name_the_app_is_not_a_phrase(self):
        self.assertEqual(keys.phrase_key(parts_of("Moved \\(total) files")), (None, []))
        self.assertEqual(keys.phrase_key(parts_of("Tidy Folder")), (None, []))

    def test_an_interpolation_app_intents_would_not_spell_is_reported(self):
        key, problems = keys.phrase_key(parts_of("Tidy \\(name) with \\(.applicationName)"))
        self.assertEqual(len(problems), 1)
        self.assertIn("'name'", problems[0])

    def test_phrases_are_kept_apart_from_the_rest_of_an_intent(self):
        import tempfile
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "Shortcuts.swift").write_text(
                'import AppIntents\n'
                'struct S: AppShortcutsProvider {\n'
                '    static var appShortcuts: [AppShortcut] {\n'
                '        AppShortcut(\n'
                '            intent: A(),\n'
                '            phrases: ["Sort \\(\\.$folder) with \\(.applicationName)"],\n'
                '            shortTitle: "Sort"\n'
                '        )\n'
                '    }\n'
                '}\n'
            )
            found, phrases, problems = keys.declared_keys(root)
        self.assertEqual(problems, [])
        self.assertEqual(found, {"Sort"})
        self.assertEqual(phrases, {"Sort ${folder} with ${applicationName}"})

    def test_a_table_is_read_from_its_own_catalog(self):
        import json
        import tempfile
        both = {"localizations": {"en": {}, "pl": {}}}
        english = {"localizations": {"en": {}}}
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "AppShortcuts.xcstrings").write_text(json.dumps({"strings": {
                "Sort with ${applicationName}": both,
                "Tidy with ${applicationName}": english,
            }}))
            self.assertEqual(
                keys.catalog_keys(root, "pl", "AppShortcuts"), {"Sort with ${applicationName}"}
            )
            self.assertEqual(len(keys.catalog_keys(root, "en", "AppShortcuts")), 2)
            self.assertEqual(keys.catalog_keys(root, "pl"), set())

    def test_a_phrase_translated_only_in_localizable_fails_the_gate(self):
        # The mistake this table check exists for: the phrase "translated" under
        # the key the rest of an intent's text would have, where nothing reads it.
        import contextlib
        import io
        import json
        import os
        import tempfile
        entry = {"localizations": {"en": {}, "pl": {}}}
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "Sources" / "Sortbot").mkdir(parents=True)
            (root / "Resources").mkdir()
            (root / "Sources" / "Sortbot" / "Shortcuts.swift").write_text(
                'import AppIntents\n'
                'let phrases = ["Tidy a folder with \\(.applicationName)"]\n'
            )
            (root / "Resources" / "Localizable.xcstrings").write_text(
                json.dumps({"strings": {"Tidy a folder with %@": entry}})
            )
            errors = io.StringIO()
            arguments, here = sys.argv, os.getcwd()
            try:
                os.chdir(root)
                sys.argv = ["localisation-keys.py", "check", "Sortbot"]
                with contextlib.redirect_stderr(errors), contextlib.redirect_stdout(io.StringIO()):
                    status = keys.main()
            finally:
                os.chdir(here)
                sys.argv = arguments
        self.assertEqual(status, 1)
        report = errors.getvalue()
        self.assertIn("[en] missing from AppShortcuts: Tidy a folder with ${applicationName}", report)
        self.assertIn("[pl] missing from AppShortcuts: Tidy a folder with ${applicationName}", report)
        self.assertIn("[en] unused: Tidy a folder with %@", report)


if __name__ == "__main__":
    unittest.main()
