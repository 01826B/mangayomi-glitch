#!/bin/sh
set -eu
tag=${1:?release tag required}
test "$(git cat-file -t "refs/tags/$tag")" = tag
git for-each-ref --format='%(contents)' "refs/tags/$tag" > release-notes-glitch.txt
grep -q '[^[:space:]]' release-notes-glitch.txt
