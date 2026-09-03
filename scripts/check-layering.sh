#!/bin/bash
# Fails when a module depends outward, or sideways within its own layer.
#
# Its own gate because the failure is invisible: the code builds, the tests
# pass, and the only evidence is a package manifest nobody re-reads.
set -euo pipefail
cd "$(dirname "$0")/.."

exec python3 scripts/check-layering.py
