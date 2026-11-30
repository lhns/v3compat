#!/bin/bash
# fmasize.sh REPS: per-form FMA cost under the client, and Bench's rounds native / empty client / client.
set -u
grep -m1 'model name' /proc/cpuinfo
DR=$HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' cmake/FetchDynamoRIO.cmake)/
cmake -S lab/nullclient -B /tmp/null-b -DDynamoRIO_DIR=${DR}cmake >/dev/null && cmake --build /tmp/null-b >/dev/null || exit 1
RUN=$PWD/build/inst/bin/v3compat-run
for r in $(seq ${1:-5}); do
  $RUN -- /tmp/bench/fma | grep -E 'micro' | sed "s/^/RESULT fma rep=$r /"
  for c in native null client; do
    case $c in native) p="";; null) p="${DR}bin64/drrun -code_api -no_enable_reset -disable_traces -no_ignore_syscalls -c /tmp/null-b/libnull.so --";; client) p="$RUN --";; esac
    $p java -XX:UseAVX=2 -cp /tmp/bench/classes Bench 8 1 2>&1 | grep -E '^(round|total|checksum)' | sed "s/^/RESULT bench $c rep=$r /"
  done
done
