#!/bin/bash
# eintrab.sh RUNS BASE FIX: the client built against two fork commits, interleaved run by run. Cells: sig_eintr
# (sig-eintr's program, a run alive at 60 s is a hang) and lab/eintr/restartwin in each mode (100 trials a run, a
# handled SIGUSR1 against a SIGCHLD storm; exit 3 a hang, 1 a wrong result). RESULT arm cell: ok/runs, hangs, wrong.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift
gcc -O2 -o /tmp/restartwin lab/eintr/restartwin.c -lpthread || { echo "RESULT broken: restartwin"; exit 1; }
for e in base=$1 fix=$2; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -30 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
done
cells="sig_eintr susp susp-r pause pause-r sleep sleep-r"
declare -A ok hang wrong
for i in $(seq $N); do for c in $cells; do for a in base fix; do
  if [ $c = sig_eintr ]; then cmd="/tmp/$a/build/test/sig_eintr"; t=60; else cmd="/tmp/restartwin $c 100"; t=60; fi
  timeout -s KILL $t /tmp/$a/build/inst/bin/v3compat-run -- $cmd >/tmp/o 2>&1; rc=$?
  k=$a.$c
  if [ $rc = 0 ] && grep -q '^PASS' /tmp/o; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
  elif [ $rc = 137 ] || [ $rc = 3 ]; then hang[$k]=$(( ${hang[$k]:-0} + 1 )); echo "== $a $c run $i hang (rc $rc): $(grep -v '^PASS' /tmp/o | tail -2 | tr '\n' ' ')"
  else wrong[$k]=$(( ${wrong[$k]:-0} + 1 )); echo "== $a $c run $i rc $rc: $(grep -v ' ok$' /tmp/o | head -3 | tr '\n' ' ')"; fi
done; done; done
for c in $cells; do for a in base fix; do k=$a.$c
  echo "RESULT $a $c: ${ok[$k]:-0}/$N ok, hangs ${hang[$k]:-0}, wrong ${wrong[$k]:-0}"
done; done
