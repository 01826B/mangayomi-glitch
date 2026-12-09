#!/bin/sh
set -eu
jq -e '
  if all(.apps[].versions[];
    (.marketingVersion | type == "string") and
    (.marketingVersion | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")))
  then . else error("Missing Glitch display version") end
  | .identifier = "com.kodjodevf.mangayomi.glitch.feather"
  | .apps |= map(
      .versions |= map(.version = .marketingVersion)
      | .version = .versions[0].version
      | .buildVersion = .versions[0].buildVersion
      | .versionDate = .versions[0].date
      | .downloadURL = .versions[0].downloadURL
      | .size = .versions[0].size
    )
' "$1"
