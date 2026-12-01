#!/bin/bash
# fmasig.sh RUNS QUITS: the scalar FMA under signals. fma_inline fpe and segv: an exception raised inside a site, every
# register checked. regstress fmajit: the sites in mmap'd code, every ymm and the GPRs they use checked wherever a
# thread is stopped. The module blocks with their FMA sites. Then Java Bench under QUITS runs of repeated SIGQUIT.
cd "$(dirname "$0")/.." || exit 1
. lab/loop.sh
grep -m1 "model name" /proc/cpuinfo
mkdir -p lab-out
export PATH="${JAVA_HOME_21_X64:-/usr/lib/jvm/default}/bin:$PATH"
RUN="build/inst/bin/v3compat-run --"; RS=build/test/regstress
N=${1:-30}
for m in fpe segv; do
  $RUN build/test/fma_inline $m > lab-out/t_$m.out 2>&1
  echo "RESULT fma_inline $m rc=$? $(tail -4 lab-out/t_$m.out | tr '\n' ' ' | cut -c1-400)"
done
build/test/fma_inline fpe > lab-out/t_native.out 2>&1; echo "RESULT fma_inline fpe native rc=$? $(tail -1 lab-out/t_native.out)"
timeout 30 $RS 4 3 fmajit sig > lab-out/native_fmajit_sig.out 2>&1; echo "RESULT native fmajit sig rc=$? $(tail -1 lab-out/native_fmajit_sig.out)"
for k in "fmajit sig kio" "fmajit kio"; do loop "fma_${k// /_}" $N 60 $RUN $RS 8 3 $k; done
loop blocks_sig_kio $N 60 $RUN $RS 8 3 sig kio
loop blocks_jit_sig $N 60 $RUN $RS 8 3 jit sig
nat=$(java -XX:UseAVX=2 -cp /tmp/bench/classes Bench 8 1 | grep '^checksum')
for i in $(seq ${2:-3}); do
  [ "${2:-3}" = 0 ] && break
  $RUN java -XX:UseAVX=2 -cp /tmp/bench/classes Bench 8 1 >lab-out/q$i.out 2>lab-out/q$i.err &
  pid=$!; q=0
  while kill -0 $pid 2>/dev/null; do kill -QUIT $pid 2>/dev/null; q=$((q+1)); sleep 0.3; done
  wait $pid; rc=$?
  got=$(grep '^checksum' lab-out/q$i.out)
  echo "RESULT sigquit run $i rc=$rc quits=$q native=[$nat] client=[$got] $([ "$nat" = "$got" ] && echo SAME || echo DIFFERENT)"
done
