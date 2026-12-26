#!/usr/bin/env bash
set -euo pipefail
file="${1:?usage: ipa_sha256.sh <package>}"
[[ -f "$file" ]] || { echo "missing package: $file" >&2; exit 1; }
(
  cd "$(dirname "$file")"
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$(basename "$file")" > "$(basename "$file").sha256"
  else
    sha256sum "$(basename "$file")" > "$(basename "$file").sha256"
  fi
)
