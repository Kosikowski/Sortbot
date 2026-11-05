#!/usr/bin/env python3
"""Fails when project.yml lacks a usage description, or has a vague one.

A missing one shows the user a blank alert and App Review rejects the app.
"""
import json
import pathlib
import re
import sys

KEYS = [
    "NSDocumentsFolderUsageDescription",
    "NSDesktopFolderUsageDescription",
    "NSDownloadsFolderUsageDescription",
    "NSAppleMusicUsageDescription",
    "NSRemovableVolumesUsageDescription",
    "NSNetworkVolumesUsageDescription",
    "NSFileProviderDomainUsageDescription",
]


def problems(text):
    for key in KEYS:
        found = re.search(rf"^ *{key}: >-\n +(.+)$", text, re.MULTILINE)
        if not found:
            yield f"{key} is missing"
        elif len(found.group(1)) < 80:
            yield f"{key} is too short to explain the use"
        elif "for example" not in found.group(1):
            yield f"{key} gives no example"


LANGUAGES = ["pl", "de", "fr", "es", "it", "pt-BR", "nl", "sv", "tr", "ja", "ko", "zh-Hans", "zh-Hant"]


def catalog_problems(catalog):
    for key in KEYS:
        localizations = catalog["strings"].get(key, {}).get("localizations", {})
        for language in LANGUAGES:
            if not localizations.get(language, {}).get("stringUnit", {}).get("value"):
                yield f"{key} has no {language} version"


def main():
    path = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "project.yml")
    found = list(problems(path.read_text()))
    if "com.apple.security.files.user-selected.executable: true" not in path.read_text():
        found.append("the user-selected executable entitlement is missing: sorted scripts and apps would be quarantined")
    catalog = path.parent / "Resources/InfoPlist.xcstrings"
    found += list(catalog_problems(json.loads(catalog.read_text())))
    for problem in found:
        print(f"FAIL: {problem}", file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
