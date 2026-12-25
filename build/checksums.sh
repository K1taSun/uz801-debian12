#!/bin/bash
# Refreshes SHA256SUMS. Run after every change in the package - the installer checks these sums.
set -euo pipefail
cd "$(dirname "$0")/.."
find . \( -name .git -o -name work -o -name 'backup-*' -o -name firmware -o -name tools \) -prune -o -type f ! -name 'SHA256SUMS*' ! -name '.git*' ! -name '*.state.json' -print |
    sed 's#^\./##' | LC_ALL=C sort | tr '\n' '\0' | xargs -0 sha256sum | sed 's/ \*/  /' > SHA256SUMS.new
mv SHA256SUMS.new SHA256SUMS
