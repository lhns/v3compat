#!/bin/bash
# jitsegv.sh RUNS SHA: regstress 8 3 fmajit sig under DynamoRIO alone (release, traces on) at fork commit SHA, which
# prints LABJ lines (protection history of the page) when a SIGSEGV is passed to the app.
cd "$(dirname "$0")/.." || { echo "RESULT broken: no repo root"; exit 1; }
grep -m1 "model name" /proc/cpuinfo
N=$1; SHA=$2
{ git clone -q https://github.com/lhns/dynamorio /tmp/src && git -C /tmp/src checkout -q $SHA &&
  git -C /tmp/src submodule update -q --init --depth 1 third_party/elfutils &&
  cmake -S /tmp/src -B /tmp/b -DCMAKE_ASM_COMPILER=as -DCMAKE_INSTALL_PREFIX=/tmp/dr -DBUILD_DOCS=OFF -DBUILD_TESTS=OFF \
    -DBUILD_SAMPLES=OFF -DBUILD_CLIENTS=OFF && cmake --build /tmp/b --target install -j$(nproc); } >/tmp/b.log 2>&1 ||
  { grep -m5 -B2 -A5 -E 'error:|make.*Error' /tmp/b.log; echo "RESULT broken: build of $SHA failed"; exit 1; }
bad=0; labj=0; codes=""
for i in $(seq $N); do
  timeout -s KILL 60 /tmp/dr/bin64/drrun -no_enable_reset -no_ignore_syscalls -stderr_mask 15 -- build/test/regstress 8 3 fmajit sig \
    >/dev/null 2>/tmp/s.err; rc=$?
  grep -q LABJ /tmp/s.err && labj=$((labj+1))
  if [ $rc != 0 ] || grep -q LABJ /tmp/s.err; then
    [ $rc != 0 ] && { bad=$((bad+1)); codes="$codes $rc"; }
    echo "--- run $i rc=$rc"; grep -v "^WARNING: cannot find\|does not appear" /tmp/s.err | head -60
  fi
done
echo "RESULT jitsegv: $bad of $N bad (codes:$codes), $labj with LABJ"
