#!/bin/bash
# ctestab.sh ROUNDS BASE FIX: the ctest suite built against two fork commits, test by test, base and fix interleaved,
# ROUNDS times. A test still running at 240 s gets each process's threads (state, wchan, SigPnd, SigBlk) and gdb
# backtraces with DynamoRIO's symbols before ctest's 300 s kill. TESTS (env) is a regex of test names. RESULT arm: failed
# runs by test, and runs.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A DRD
for e in base=$1 fix=$2; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  DRD[$n]=$HOME/.cache/v3compat/dr-$c
done
dump() {  # dump ARM: every process below the running ctest
  local sym=$(ls ${DRD[$1]}/lib64/release/libdynamorio.so.debug 2>/dev/null || echo ${DRD[$1]}/lib64/release/libdynamorio.so)
  for p in $(pgrep -f "^/tmp/$1/build|v3compat-run|libdynamorio" ; pgrep -P $(pgrep -n ctest) 2>/dev/null); do
    [ -d /proc/$p ] || continue
    echo "  pid $p: $(tr '\0' ' ' < /proc/$p/cmdline | cut -c1-160)"
    for t in $(ls /proc/$p/task); do
      echo "    $t $(cut -d' ' -f3,14,15 /proc/$p/task/$t/stat) $(cat /proc/$p/task/$t/wchan) $(grep 'SigPnd\|SigBlk' /proc/$p/task/$t/status | tr -d '\t' | tr '\n' ' ')"
    done | head -40
    lb=$(grep -m1 'libdynamorio.so' /proc/$p/maps | cut -d- -f1)
    if [ -n "$lb" ]; then
      sudo timeout 120 gdb -q -batch -p $p -ex "add-symbol-file $sym -o 0x$lb-0x71000000" -ex 'thread apply all bt 14' 2>&1 | grep '^#\|^Thread' | head -150
    fi
  done
}
chmod o+x "$HOME"
tests=$(ctest --test-dir /tmp/base/build -N | sed -n 's/^ *Test *#[0-9]*: //p' | grep -E "${TESTS:-.}")
echo "$(echo "$tests" | wc -l) tests"
declare -A bad runs
for i in $(seq $N); do for t in $tests; do for a in base fix; do
  ctest --test-dir /tmp/$a/build -R "^$t\$" --timeout 300 --output-on-failure >/tmp/ct.out 2>&1 &
  c=$!; s=0
  while kill -0 $c 2>/dev/null; do
    sleep 1; s=$((s+1))
    [ $s = 240 ] && { echo "== $a $t round $i alive at 240 s"; dump $a; }
  done
  wait $c; rc=$?; runs[$a]=$(( ${runs[$a]:-0} + 1 ))
  if [ $rc != 0 ]; then bad[$a]="${bad[$a]} $t"; echo "== $a $t round $i: FAIL"; grep -v '^$' /tmp/ct.out | tail -15; fi
done; done; done
for a in base fix; do echo "RESULT $a: ${runs[$a]} runs; failed:${bad[$a]:- none}"; done
