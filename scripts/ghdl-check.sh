#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs random circuits in GHDL (apt install ghdl) and in Gatewise, and
# compares every change of every output.
#
#   zig build ghdl-check -- [circuits, 200] [first seed, 0]
#
# The build passes the program that writes the circuits first.
set -eu
tool=$(realpath "$1")
count=${2:-200}
first=${3:-0}
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
one='
set -eu
mkdir "$1/$3"; cd "$1/$3"
"$2" vhdl "$3" > c.vhd
"$2" changes "$3" | sort > ours
ghdl -a --std=08 c.vhd
ghdl -r --std=08 "c$3" --stop-time=2000ps | grep -v "simulation stopped" | sort > theirs || true
cmp -s ours theirs || { echo "seed $3 differs:"; diff ours theirs | head -5; exit 1; }
wc -l < ours > ../"$3".count
'
seq "$first" $((first + count - 1)) | xargs -P "$(nproc)" -n 1 sh -c "$one" check "$dir" "$tool"
cat "$dir"/*.count | awk -v n="$count" '{ s += $1 } END { print n " circuits alike, " s " changes" }'
