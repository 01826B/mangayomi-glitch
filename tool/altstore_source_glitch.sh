#!/bin/sh
set -eu
directory=$1
base=${2%/}
display_version=$3
build=$4
set -- "$directory"/mangayomi-glitch-*-ios-unsigned.ipa
test "$#" = 1 && test -f "$1"
ipa=$1
size=$(wc -c < "$ipa" | tr -d ' ')
plist=$(python3 - "$ipa" <<'PY'
import plistlib, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
name = [n for n in z.namelist() if n.endswith('.app/Info.plist') and n.count('/') == 2][0]
p = plistlib.loads(z.read(name))
print(p['CFBundleIdentifier'], p['CFBundleShortVersionString'], p['CFBundleVersion'], p.get('MinimumOSVersion', ''))
PY
)
bundle_id=${plist%% *}; rest=${plist#* }
version=${rest%% *}; rest=${rest#* }
build=${rest%% *}; rest=${rest#* }
min_os=${rest}
test -n "$min_os" || min_os=$(sed -n "s/^platform :ios, '\(.*\)'.*/\1/p" ios/Podfile)
note="Mangayomi Glitch $display_version"
privacy=$(sed -n '/UsageDescription<\/key>/{N;s/.*<key>\(.*\)<\/key>.*<string>\(.*\)<\/string>.*/\1\t\2/p;}' ios/Runner/Info.plist \
  | jq -Rn '[inputs | split("\t") | {(.[0]): .[1]}] | add // {}')
jq -n --arg base "$base" --arg bundle "$bundle_id" --arg version "$version" --arg build "$build" --arg display "$display_version" \
  --arg note "$note" --arg url "$base/$(basename "$ipa")" --argjson size "$size" --arg min_os "$min_os" --argjson privacy "$privacy" '
  {
    name: "Mangayomi Glitch",
    subtitle: "Mangayomi Glitch",
    description: "Mangayomi Glitch",
    iconURL: ($base + "/icon.png"),
    website: ($base + "/"),
    apps: [{
      name: "Mangayomi Glitch",
      bundleIdentifier: $bundle,
      developerName: "Glitch",
      subtitle: "Mangayomi Glitch",
      localizedDescription: "Mangayomi Glitch",
      iconURL: ($base + "/icon.png"),
      category: "entertainment",
      versions: [{
        version: $version,
        buildVersion: $build,
        marketingVersion: $display,
        date: (now | todate),
        localizedDescription: $note,
        downloadURL: $url,
        size: $size,
        minOSVersion: $min_os
      }],
      appPermissions: { entitlements: [], privacy: $privacy }
    }]
  }'
