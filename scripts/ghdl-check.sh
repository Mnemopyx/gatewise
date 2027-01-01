#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs random circuits, and chips with random inputs, in GHDL (apt install
# ghdl) and in Gatewise, and compares every change of every output.
#
#   zig build ghdl-check -- [of each, 200] [first seed, 0]
#
# The build passes the program that writes them first.
set -eu
tool=$(realpath "$1")
chips=$(realpath "$(dirname "$0")/../bench/chips.vhd")
count=${2:-200}
first=${3:-0}
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
one='
set -eu
mkdir "$1/$4$5"; cd "$1/$4$5"
"$2" "$4" "$5" > c.vhd
if [ "$4" = chip ]; then
  "$2" chip-changes "$5" | sort > ours
  ghdl -a --std=08 "$3" c.vhd
  stop=
else
  "$2" changes "$5" | sort > ours
  ghdl -a --std=08 c.vhd
  stop=--stop-time=2000ps
fi
ghdl -r --std=08 "c$5" $stop | grep -v "simulation stopped" | tr "[:lower:]" "[:upper:]" | sort > theirs || true
tr "[:lower:]" "[:upper:]" < ours | sort | cmp -s - theirs || { echo "$4 $5 differs:"; diff ours theirs | head -5; exit 1; }
wc -l < ours > ../"$4$5".count
'
for what in vhdl chip; do
  seq "$first" $((first + count - 1)) | xargs -P "$(nproc)" -n 1 sh -c "$one" check "$dir" "$tool" "$chips" "$what"
  name=circuits; [ "$what" = chip ] && name=chips
  cat "$dir/$what"*.count | awk -v n="$count" -v w="$name" '{ s += $1 } END { print n " " w " alike, " s " changes" }'
done
