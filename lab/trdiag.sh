#!/bin/bash
# trdiag.sh REPS: why traces off slows `short` (regstress 8 1 sig jit) on AMD. Fork pin: the flush-synch fix plus
# flush statistics. Modes sig jit, jit, sig; traces off (default) and on; interleaved per rep; each run's wall time,
# regstress counts and the last flush-statistics line.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo; nproc
N=${1:-10}
for r in $(seq $N); do
  for mode in "sig jit" "jit" "sig"; do for tr in off on; do
    o=; [ $tr = on ] && o=-enable_traces
    st=$(date +%s%N); V3COMPAT_DR_OPTS=$o timeout 120 build/inst/bin/v3compat-run -- build/test/regstress 8 1 $mode >/tmp/o 2>/tmp/e; rc=$?
    ms=$(( ($(date +%s%N) - st) / 1000000 ))
    echo "RUN mode=${mode// /+} traces=$tr rep=$r rc=$rc ms=$ms $(cat /tmp/o)"
    grep '@@DRSTAT' /tmp/e | tail -1 | sed 's/^/  /'
  done; done
done
