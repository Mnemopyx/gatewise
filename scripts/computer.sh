#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# The small computer of bench/computer.zig in GHDL and in Gatewise: first
# that every net changes alike, then how long a clock cycle takes each.
#
#   zig build computer -- [copies, 1] [passes to time in GHDL, 300; 0 for none]
#
# GHDL is timed by what a longer run takes more than a short one, so that
# neither its compiler nor its start counts. The best of a few runs counts,
# for each. Every GHDL there is, is tried:
# apt install ghdl-mcode ghdl-llvm. Runs follow one another, alone.
set -eu
tool=$(realpath "$1")
chips=$(realpath "$(dirname "$0")/../bench/chips.vhd")
copies=${2:-1}
passes=${3:-300}
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

build() { # ghdl, file
  "$1" -a -O2 --std=08 "$chips" "$2"
  "$1" -e -O2 --std=08 computer
}
seconds() { # a command: what it took, the best of three
  for _ in 1 2 3; do
    t0=$(date +%s%N); "$@" > out 2>&1; t1=$(date +%s%N)
    echo $((t1 - t0))
  done | sort -n | head -1
}

cd "$dir"
for level in chips gates; do
  mkdir $level; cd $level
  "$tool" watched $level "$copies" 4 > w.vhd
  ghdl -a --std=08 "$chips" w.vhd
  ghdl -r --std=08 computer | grep -v "simulation finished" | tr "[:lower:]" "[:upper:]" | sort > theirs
  "$tool" changes $level "$copies" 4 | tr "[:lower:]" "[:upper:]" | sort > ours
  cmp -s ours theirs || { echo "$level differs:"; diff ours theirs | head; exit 1; }
  echo "$level: $(wc -l < ours) changes alike"
  cd ..
done

[ "$passes" = 0 ] && exit
for level in chips gates; do
  for _ in 1 2 3 4 5; do "$tool" time $level "$copies" $((passes * 4)); done | sort -n | head -1 | while read -r us each changes parts; do
    echo "$level, $parts parts, $changes changes a cycle: Gatewise $us us a cycle, $each ns a change"
  done
  for g in ghdl-mcode ghdl-llvm; do
    command -v $g > /dev/null || continue
    for p in 2 $((passes + 2)); do
      mkdir "$level-$g-$p"; cd "$level-$g-$p"
      "$tool" vhdl $level "$copies" "$p" > c.vhd
      build $g c.vhd
      seconds $g -r --std=08 computer > ns
      want=$(((3 * (p - 1) + 5) % 256)); i=0
      while [ $i -lt 8 ]; do
        grep -q "OUT$i '$((want >> i & 1))'" out || { echo "$g is wrong:"; cat out; exit 1; }
        i=$((i + 1))
      done
      cd ..
    done
    awk -v g=$g -v n=$((passes * 16)) 'NR == 1 { a = $1 } NR == 2 { printf "  %s: %.1f us a cycle\n", g, ($1 - a) / n / 1000 }' \
      "$level-$g-2/ns" "$level-$g-$((passes + 2))/ns"
  done
done
