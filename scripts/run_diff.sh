#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
ref=ref_driver/target/release/ref_driver.exe
odin=build/odin_driver.exe
mkdir -p reports/diff
rm -f testdata/out_*.txt
fail=0
for s in scripts/*.ops; do
  name=$(basename "$s" .ops)
  "$ref" "$s" > "reports/diff/ref_$name.out"
  if [ "$name" = "fileio" ]; then
    rm -rf /tmp/ref_out_files && mkdir -p /tmp/ref_out_files
    cp testdata/out_*.txt /tmp/ref_out_files/
  fi
  "$odin" "$s" > "reports/diff/odin_$name.out"
  if diff -u "reports/diff/ref_$name.out" "reports/diff/odin_$name.out" > "reports/diff/diff_$name.txt"; then
    echo "STATE PASS $name ($(wc -l < reports/diff/ref_$name.out) lines)"
  else
    echo "STATE FAIL $name"
    cat "reports/diff/diff_$name.txt"
    fail=1
  fi
  if [ "$name" = "fileio" ]; then
    for f in /tmp/ref_out_files/*; do
      b=$(basename "$f")
      if cmp -s "$f" "testdata/$b"; then
        echo "FILE PASS $b"
      else
        echo "FILE FAIL $b"
        fail=1
      fi
    done
  fi
done
exit $fail
