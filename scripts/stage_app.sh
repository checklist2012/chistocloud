#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/chistocloud.app
rm -rf "$app"
mkdir -p "$app"
cp -R build/stage/chistocloud.app/. "$app/"
cp Info.plist "$app/"
cp build/fat/chistocloud "$app/chistocloud"
chmod 755 "$app/chistocloud"
