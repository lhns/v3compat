#!/bin/bash
# fmasig.sh RUNS: the scalar FMA under asynchronous signals (regstress fmajit: mmap'd code, every ymm and the GPRs the
# sites use checked wherever the thread stops; the module blocks with their FMA sites), then Java Bench under SIGQUIT.
cd "$(dirname "$0")/.." || exit 1
. lab/loop.sh
grep -m1 "model name" /proc/cpuinfo
mkdir -p lab-out
export PATH="${JAVA_HOME_21_X64:-/usr/lib/jvm/default}/bin:$PATH"
RUN="build/inst/bin/v3compat-run --"; RS=build/test/regstress
N=${1:-30}
for k in "fmajit sig kio" "fmajit kio" "fmajit sig"; do loop "fma_${k// /_}" $N 60 $RUN $RS 8 3 $k; done
loop blocks_sig_kio $N 60 $RUN $RS 8 3 sig kio
loop blocks_jit_sig $N 60 $RUN $RS 8 3 jit sig
nat=$(java -XX:UseAVX=2 -cp /tmp/bench/classes Bench 8 1 | grep '^checksum')
for i in $(seq ${2:-3}); do
  $RUN java -XX:UseAVX=2 -cp /tmp/bench/classes Bench 8 1 >lab-out/q$i.out 2>lab-out/q$i.err &
  pid=$!; q=0
  while kill -0 $pid 2>/dev/null; do kill -QUIT $pid 2>/dev/null; q=$((q+1)); sleep 0.3; done
  wait $pid; rc=$?
  got=$(grep '^checksum' lab-out/q$i.out)
  echo "RESULT sigquit run $i rc=$rc quits=$q native=[$nat] client=[$got] $([ "$nat" = "$got" ] && echo SAME || echo DIFFERENT)"
done
