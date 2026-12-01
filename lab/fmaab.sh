#!/bin/bash
# fmaab.sh N: regstress 8 3 fmajit sig on DynamoRIO alone and with the empty client, per arm of lab/arms.sh (each
# arm's own DynamoRIO), N runs each, interleaved, 60 s limit. Per arm and kind: bad runs, hangs, codes, slowest run.
# The first two cores per arm and kind are kept with the pc, the mapping it falls in, and a backtrace.
grep -m1 "model name" /proc/cpuinfo
N=${1:-90}
source lab/arms.sh
RS=build/test/regstress
CD=/tmp/fma-core; mkdir -p $CD lab-out/keep; sudo sysctl -q kernel.core_pattern="$CD/core.%p"
declare -A DR NULL bad hang runs codes slow kept
for a in $ARMS; do [ $a = native ] && continue
  d=$(dirname $(dirname $(dirname ${DBG[$a]}))); DR[$a]=$d/bin64/drrun
  cmake -S lab/nullclient -B /tmp/null-$a -DDynamoRIO_DIR=$d/cmake >/dev/null && cmake --build /tmp/null-$a >/dev/null || exit 1
  NULL[$a]=/tmp/null-$a/libnull.so
done
for i in $(seq $N); do for kind in dr null; do for a in $ARMS; do [ $a = native ] && continue
  k="$kind $a"; runs[$k]=$(( ${runs[$k]:-0} + 1 ))
  c=""; [ $kind = null ] && c="-c ${NULL[$a]}"
  rm -f $CD/core.*; st=$(date +%s%N)
  timeout -s KILL 60 bash -c "ulimit -c unlimited; exec ${DR[$a]} -no_enable_reset -no_ignore_syscalls $c -- $RS 8 3 fmajit sig" >/tmp/fa.out 2>/tmp/fa.err; rc=$?
  ms=$(( ($(date +%s%N) - st) / 1000000 )); [ $ms -gt ${slow[$k]:-0} ] && slow[$k]=$ms
  if [ $rc != 0 ]; then bad[$k]=$(( ${bad[$k]:-0} + 1 )); codes[$k]="${codes[$k]} $rc"; [ $rc = 137 ] && hang[$k]=$(( ${hang[$k]:-0} + 1 )); fi
  core=$(ls $CD/core.* 2>/dev/null | head -1)
  if [ -n "$core" ] && [ ${kept[$k]:-0} -lt 2 ]; then
    kept[$k]=$(( ${kept[$k]:-0} + 1 )); f=lab-out/keep/$kind.$a.${kept[$k]}.txt
    gdb -q -batch -c $core $RS -ex 'p $_siginfo' -ex 'info registers rip rsp' -ex 'x/6i $pc' -ex 'info proc mappings' -ex 'bt 8' > $f 2>&1
    cp /tmp/fa.err $f.err
  fi
  rm -f $CD/core.*
done; done; done
for k in "${!runs[@]}"; do echo "RESULT fmajit $k: ${bad[$k]:-0} of ${runs[$k]} bad (hang ${hang[$k]:-0}; codes:${codes[$k]}; slowest ${slow[$k]} ms)"; done | sort
