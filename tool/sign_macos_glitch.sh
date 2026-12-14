#!/bin/sh
set -eu
app=$1
leaf=ca2f40aaf6c1da068a753f8ebedbbe7ff2734830
test -d "$app/Contents"
if [ -z "${MACOS_SIGN_P12_BASE64:-}" ] || [ -z "${MACOS_SIGN_P12_PASSWORD:-}" ]; then
  if [ -n "${CI_COMMIT_TAG:-}" ]; then echo "macOS signing: certificate variables not set on a tag pipeline"; exit 1; fi
  echo "macOS signing: certificate variables not set, the app stays ad-hoc signed"
  exit 0
fi
root=$(cd "$(dirname "$0")/.." && pwd)
grep -q "let leaf = \"$leaf\"" "$root/macos/SecretsHelperGlitch/main.swift"
helper="$(cd "$app/Contents/MacOS" && pwd)/Mangayomi Glitch Secrets"
(cd "$root/macos" && xcrun swiftc -O -target arm64-apple-macos12.0 Runner/KeychainSecretStoreGlitch.swift SecretsHelperGlitch/main.swift -o "$helper")
work=$(mktemp -d)
keychain="$work/sign.keychain-db"
trap 'security delete-keychain "$keychain" 2>/dev/null || true; rm -rf "$work"' EXIT HUP INT TERM
echo "$MACOS_SIGN_P12_BASE64" | base64 -d > "$work/sign.p12"
security create-keychain -p "$MACOS_SIGN_P12_PASSWORD" "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p "$MACOS_SIGN_P12_PASSWORD" "$keychain"
security import "$work/sign.p12" -k "$keychain" -P "$MACOS_SIGN_P12_PASSWORD" -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$MACOS_SIGN_P12_PASSWORD" "$keychain" > /dev/null
codesign --force --deep --preserve-metadata=identifier,entitlements --sign "$leaf" --keychain "$keychain" "$app"
codesign --verify --deep --strict "$app"
codesign -d -r- "$app" 2>&1 | grep -i "designated => identifier \"me.espr.mangayomi\" and certificate leaf = H\"$leaf\""
