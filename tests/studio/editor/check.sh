#!/bin/bash
# The Editor's own tests; run by tests/check-offline.sh. No game and no save.
set -euo pipefail
cd "$(dirname "$0")/../../.."
python3 -I tests/studio/editor/catalog.py
python3 -I tests/studio/editor/compare.py
python3 -I tests/studio/editor/read.py
python3 -I tests/studio/editor/change.py
python3 -I tests/studio/editor/splits.py
python3 -I tests/studio/editor/backup.py
