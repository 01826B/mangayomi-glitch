#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
device=${GLITCH_TEST_SIMULATOR:-booted}
bundle=me.espr.mangayomi.harness
harness=tool/test_ios_download_suspension_glitch.swift
source tool/prepare_ios_download_harness_glitch.sh
python3 tool/test_ios_download_server_glitch.py &
server=$!
trap 'kill $server 2>/dev/null; xcrun simctl terminate "$device" "$bundle" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
sleep 1
python3 tool/check_ios_download_suspension_glitch.py "$bundle"
