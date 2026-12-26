#!/usr/bin/env bash
set -euo pipefail

"$1" -e "$2" | python3 -c '
import plistlib
import sys

with open("Info.plist", "rb") as source:
    bundle = plistlib.load(source)["CFBundleIdentifier"]
expected = {"application-identifier": bundle, "keychain-access-groups": [bundle]}
if sys.argv[1] == "deb":
    expected["com.apple.private.security.no-sandbox"] = True

# ldid emits one plist per architecture
documents = sys.stdin.buffer.read().strip().split(b"</plist>")
if len(documents) != 2 or documents[-1]:
    sys.exit("expected exactly one signed slice")
for document in documents[:-1]:
    if plistlib.loads(document.strip() + b"</plist>") != expected:
        sys.exit("unexpected " + sys.argv[1] + " entitlements")
' "$3"
