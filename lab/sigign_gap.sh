#!/bin/bash
# sigign_gap.sh KIND [traces]: vfork_sigign handler mode under the client, per send gap (pauses between kills):
# wall time and the signals the children handled, 3 runs each. With traces, as CI's traces-on job runs it.
grep -m1 "model name" /proc/cpuinfo
[ "$2" = traces ] && export V3COMPAT_DR_OPTS=-enable_traces
for how in clone3 vfork; do
  for gap in 0 500 2000 10000; do
    for r in 1 2 3; do
      s=$(date +%s%N)
      o=$(timeout -s KILL 120 build/inst/bin/v3compat-run -- build/test/vfork_sigign_$1 30 handler $how $gap 2>&1 | grep -E 'handled|PASS|FAIL' | tr '\n' ' ')
      echo "RESULT $1 ${2:-default} $how gap=$gap run=$r ms=$(( ($(date +%s%N) - s) / 1000000 )) $o"
    done
  done
done
