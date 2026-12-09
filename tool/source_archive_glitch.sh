#!/bin/sh
set -eu
directory=$1
ref=$2
case "$ref" in ''|*[!A-Za-z0-9._-]*) exit 1 ;; esac
mkdir -p "$directory"
git archive --format=zip --worktree-attributes \
  --prefix="mangayomi-glitch-$ref/" \
  --output="$directory/mangayomi-glitch-$ref-source.zip" HEAD
