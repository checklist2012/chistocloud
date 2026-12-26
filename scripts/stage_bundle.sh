#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage=build/stage/chistocloud.app
rm -rf "$stage"
mkdir -p "$stage"
cp app/icons/*.png "$stage/"
cp app/launch/*.png "$stage/"
cp app/*.strings "$stage/" 2>/dev/null || true
cp resources/cacert.pem "$stage/"
cp resources/licenses/* "$stage/"
cp resources/text/* "$stage/"
