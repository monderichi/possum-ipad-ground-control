#!/usr/bin/env bash
# All new-code tests (testing/NEW_CODE_TESTS.md), incl. the known-bug repros. Use RUN_SLOT_BASE=20 next to a UI run.
exec python3 "$(dirname "$0")/run.py" -j 3 newcode
