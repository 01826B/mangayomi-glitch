#!/bin/sh
set -eu
work=$1
target=$2
parent=$3
exec >"$work/install.log" 2>&1
new="$work/new/Mangayomi Glitch.app"
backup="$work/previous.app"
test -d "$new" && test -d "$target"
move() {
  /bin/mv "$1" "$2" && return
  /usr/bin/osascript - "$1" "$2" <<'APPLESCRIPT'
on run argv
  do shell script "/bin/mv " & quoted form of item 1 of argv & " " & quoted form of item 2 of argv with administrator privileges
end run
APPLESCRIPT
}
touch "$work/helper-ready"
n=0
while kill -0 "$parent" 2>/dev/null; do
  n=$((n + 1))
  test "$n" -le 120 || exit 1
  sleep 1
done
installed=0
moved=0
child=''
rollback() {
  trap - EXIT HUP INT TERM
  if test -n "$child"; then kill "$child" 2>/dev/null || true; wait "$child" 2>/dev/null || true; fi
  if test "$installed" = 1; then move "$target" "$work/failed.app" || exit 1; fi
  if test "$moved" = 1; then
    move "$backup" "$target" || exit 1
  fi
  /usr/bin/open "$target" || true
  exit 1
}
trap rollback EXIT HUP INT TERM
move "$target" "$backup"
moved=1
move "$new" "$target"
installed=1
MANGAYOMI_UPDATE_WORK="$work" "$target/Contents/MacOS/Mangayomi Glitch" >"$work/startup.log" 2>&1 &
child=$!
n=0
while test ! -f "$work/app-ready"; do
  kill -0 "$child" 2>/dev/null || exit 1
  n=$((n + 1))
  test "$n" -le 120 || exit 1
  sleep 1
done
trap - EXIT HUP INT TERM
rm -rf "$work"
