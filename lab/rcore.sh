#!/bin/bash
# rcore.sh SHA: abort and raise(SIGSEGV), natively and under DynamoRIO alone (release and debug, fork SHA): status, the
# core's top frames and DR's stderr. Proves whether a self-sent fatal signal dumps its core from the app's context.
cd "$(dirname "$0")/.." || { echo "RESULT broken: no repo root"; exit 1; }
grep -m1 "model name" /proc/cpuinfo
SHA=$1
git clone -q https://github.com/lhns/dynamorio /tmp/src && git -C /tmp/src checkout -q $SHA &&
  git -C /tmp/src submodule update -q --init --depth 1 third_party/elfutils || { echo "RESULT broken: clone"; exit 1; }
for t in rel:OFF dbg:ON; do n=${t%%:*}
  { cmake -S /tmp/src -B /tmp/b-$n -DCMAKE_ASM_COMPILER=as -DDEBUG=${t#*:} -DCMAKE_INSTALL_PREFIX=/tmp/dr-$n -DBUILD_DOCS=OFF \
      -DBUILD_TESTS=OFF -DBUILD_SAMPLES=OFF -DBUILD_CLIENTS=OFF && cmake --build /tmp/b-$n --target install -j$(nproc); } >/tmp/b.log 2>&1 ||
    { grep -m5 -B2 -A5 -E 'error:|make.*Error' /tmp/b.log; echo "RESULT broken: $n build failed"; exit 1; }
done
gcc -O1 -g lab/rcore/raise.c -o /tmp/raise
ulimit -c unlimited; sudo mkdir -p /tmp/cores && sudo chmod 1777 /tmp/cores && sudo sysctl -q -w kernel.core_pattern=/tmp/cores/core.%p
for k in abrt segv; do for m in native rel dbg; do
  rm -f /tmp/cores/core.*
  case $m in native) /tmp/raise $k 2>/tmp/e.txt;; rel) /tmp/dr-rel/bin64/drrun -- /tmp/raise $k 2>/tmp/e.txt;; dbg) /tmp/dr-dbg/bin64/drrun -debug -- /tmp/raise $k 2>/tmp/e.txt;; esac; rc=$?
  c=$(ls /tmp/cores/core.* 2>/dev/null | head -1)
  top=$([ -n "$c" ] && gdb -q -batch /tmp/raise $c -ex 'bt 6' 2>/dev/null | grep '^#' | sed -n '1,6p' | tr '\n' '|' | cut -c1-400)
  echo "RESULT $k $m rc=$rc core=$([ -n "$c" ] && echo yes || echo no) top=$top"
  grep -v 'WARNING\|does not appear' /tmp/e.txt | head -8 | sed 's/^/  ~ /'
done; done
