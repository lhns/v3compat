#!/bin/bash
# sfd.sh N: test/sig_ign.c signalfd natively, under the client, on DynamoRIO alone and with the empty client, N runs
# each, interleaved. Per arm: runs bad, and how often each check failed (a signal blocked in the kernel and a
# signalfd on it: does it reach the signalfd).
grep -m1 "model name" /proc/cpuinfo
N=${1:-10}
DR=$HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' cmake/FetchDynamoRIO.cmake)
cmake -S lab/nullclient -B /tmp/null -DDynamoRIO_DIR=$DR/cmake >/dev/null && cmake --build /tmp/null >/dev/null || exit 1
declare -A RUN=([native]="" [client]="build/inst/bin/v3compat-run --" [dr]="$DR/bin64/drrun --"
  [null]="$DR/bin64/drrun -c /tmp/null/libnull.so --")
declare -A bad fails
mkdir -p lab-out
for i in $(seq $N); do for arm in native client dr null; do
  timeout -s KILL 60 ${RUN[$arm]} build/test/sig_ign signalfd > /tmp/sfd.out 2>/tmp/sfd.err; rc=$?
  if [ $rc != 0 ] || ! grep -q '^PASS' /tmp/sfd.out; then
    bad[$arm]=$(( ${bad[$arm]:-0} + 1 ))
    [ ${bad[$arm]} -le 2 ] && { echo "== $arm rc=$rc"; cat /tmp/sfd.out; head -c 1000 /tmp/sfd.err; } >> lab-out/fails.txt
  fi
  for c in $(grep FAIL /tmp/sfd.out | sed 's/ FAIL$//' | tr ' ' '_'); do fails[$arm:$c]=$(( ${fails[$arm:$c]:-0} + 1 )); done
done; done
for arm in native client dr null; do echo "RESULT sfd $arm: ${bad[$arm]:-0} of $N bad"; done
for k in "${!fails[@]}"; do echo "RESULT sfd-check $k: ${fails[$k]} of $N"; done | sort
