#!/bin/bash
# Fails when a module asks for a string its catalogs do not carry.
#
# Worth its own gate because the failure is silent: an absent key renders as
# itself, which looks like English and passes every test that only checks the
# app runs.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 scripts/test-localisation-keys.py --quiet

exec python3 scripts/localisation-keys.py check \
    TidyDomain \
    TidyApplication \
    TidyFileSystem \
    TidyIntelligence \
    TidyLoginItem \
    TidyNotifications \
    TidyUI
