#!/bin/bash
# fsab.sh REPS: base (fork head) against this branch's fork pin, interleaved per rep: regstress fmajit sig at 6, 8
# and 12 threads under the client, and at 8 threads under the empty client padded like the client's blocks (pad)
# and the plain empty client (null). A run over 60 s counts as a hang.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
bash lab/fsbase.sh || { echo "RESULT base build failed"; exit 1; }
N=${1:-10}
pin() { sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' $1/cmake/FetchDynamoRIO.cmake; }
DRN=$HOME/.cache/v3compat/dr-$(pin .)/; DRB=$HOME/.cache/v3compat/dr-$(pin /tmp/base)/
for s in new base; do D=$DRN; [ $s = base ] && D=$DRB
  for c in nullclient nullpad; do cmake -S lab/$c -B /tmp/$c-$s -DDynamoRIO_DIR=${D}cmake >/dev/null && cmake --build /tmp/$c-$s >/dev/null || exit 1; done; done
declare -A bad tot mx
one() { # KEY CMD...
  k=$1; shift; st=$(date +%s%N)
  timeout 60 "$@" >/tmp/o 2>/tmp/e; rc=$?
  ms=$(( ($(date +%s%N) - st) / 1000000 )); tot[$k]=$(( ${tot[$k]:-0} + 1 ))
  if [ $rc != 0 ] || ! grep -q '^ok' /tmp/o; then bad[$k]=$(( ${bad[$k]:-0} + 1 )); echo "$k: rc=$rc ${ms} ms"; grep -a '@@' /tmp/e | tail -3
  elif [ $ms -gt ${mx[$k]:-0} ]; then mx[$k]=$ms; fi
}
for r in $(seq $N); do
  for s in base new; do
    R=build/inst/bin/v3compat-run; D=$DRN; [ $s = base ] && { R=/tmp/base/build/inst/bin/v3compat-run; D=$DRB; }
    for t in 6 8 12; do one $s-client-$t $R -- build/test/regstress $t 3 fmajit sig; done
    one $s-pad-8 ${D}bin64/drrun -no_enable_reset -no_ignore_syscalls -disable_traces -c /tmp/nullpad-$s/libnullpad.so -- build/test/regstress 8 3 fmajit sig
    one $s-null-8 ${D}bin64/drrun -no_enable_reset -no_ignore_syscalls -disable_traces -c /tmp/nullclient-$s/libnull.so -- build/test/regstress 8 3 fmajit sig
  done
done
for k in client-6 client-8 client-12 pad-8 null-8; do for s in base new; do
  echo "RESULT fmajit $s-$k: ${bad[$s-$k]:-0} of ${tot[$s-$k]} bad (rc != 0 or over 60 s); slowest ok run ${mx[$s-$k]:-0} ms"; done; done
