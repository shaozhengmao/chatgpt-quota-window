#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-$PWD/build/ChatGPTQuota.app}"
mkdir -p "$app/Contents/MacOS"
install -m 644 Info.plist "$app/Contents/Info.plist"
arch="$(uname -m)"
xcrun swiftc -O -target "${arch}-apple-macosx14.0" Usage.swift TiboFeed.swift main.swift -o "$app/Contents/MacOS/QuotaWindow"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
