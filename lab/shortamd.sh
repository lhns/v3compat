#!/bin/bash
# shortamd.sh REPS: why 1-second `short` runs (regstress 8 1 sig jit) take 8-15 s on EPYC 9V45/9V74: base and this
# branch's fork pin, traces off (default) and on, interleaved per rep; wall time of each. Skips other CPUs unless ANY=1.
cd "$(dirname "$0")/.." || exit 1
m=$(grep -m1 "model name" /proc/cpuinfo); echo "$m"
case "$m" in *9V45*|*9V74*) ;; *) [ -z "$ANY" ] && { echo "RESULT shortamd: skipped on this CPU"; exit 0; } ;; esac
bash lab/fsbase.sh || { echo "RESULT base build failed"; exit 1; }
N=${1:-20}
declare -A sum mx bad
for r in $(seq $N); do
  for s in base new; do for tr in off on; do
    R=build/inst/bin/v3compat-run; [ $s = base ] && R=/tmp/base/build/inst/bin/v3compat-run
    o=; [ $tr = on ] && o=-enable_traces
    st=$(date +%s%N); V3COMPAT_DR_OPTS=$o timeout 120 $R -- build/test/regstress 8 1 sig jit >/tmp/o 2>/tmp/e; rc=$?
    ms=$(( ($(date +%s%N) - st) / 1000000 )); k=$s-traces-$tr
    sum[$k]=$(( ${sum[$k]:-0} + ms )); [ $ms -gt ${mx[$k]:-0} ] && mx[$k]=$ms
    [ $rc != 0 ] && { bad[$k]=$(( ${bad[$k]:-0} + 1 )); echo "$k rep $r: rc=$rc"; }
    [ $r = 1 ] && echo "$k rep 1: ${ms} ms $(cat /tmp/o)"
  done; done
done
for k in base-traces-off base-traces-on new-traces-off new-traces-on; do
  echo "RESULT shortamd $k: mean $(( ${sum[$k]} / N )) ms, max ${mx[$k]} ms, ${bad[$k]:-0} of $N bad"; done
