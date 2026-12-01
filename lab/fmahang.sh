#!/bin/bash
# fmahang.sh CFG RUNS: regstress fmajit sig (or the reference) 20 times; CFG a: this branch, b: helpers only,
# c: origin/main's launcher and client with this branch's regstress, d: main's own regstress 8 3 sig jit.
cd "$(dirname "$0")/.." || exit 1
. lab/loop.sh
grep -m1 "model name" /proc/cpuinfo
mkdir -p lab-out
N=${2:-20}
NEW=build/inst/bin/v3compat-run; BASE=/tmp/base/build/inst/bin/v3compat-run
case $1 in
a) loop cfg_a $N 60 $NEW -- build/test/regstress 8 3 fmajit sig ;;
b) V3COMPAT_HELPERS_ONLY=1 loop cfg_b $N 60 $NEW -- build/test/regstress 8 3 fmajit sig ;;
c) loop cfg_c $N 60 $BASE -- build/test/regstress 8 3 fmajit sig ;;
d) loop cfg_d $N 60 $BASE -- /tmp/base/build/test/regstress 8 3 sig jit ;;
esac
