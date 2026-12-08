#!/bin/bash
# forcearms.sh RUNS name=commit...: lab/eintr/forcewin in each of $MODES (30 trials a run) natively and under the
# client built against each lab fork commit, which must carry the DR_FORCE_RESTART_SIG hook. Each build runs with the
# hook set to SIGUSR1 (arm NAME) and unset (arm NAMEnf), interleaved run by run. RESULT arm mode: ok/runs, hangs, wrong.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift
gcc -O2 -o /tmp/forcewin lab/eintr/forcewin.c -lpthread || { echo "RESULT broken: forcewin"; exit 1; }
arms="native"
for e in "$@"; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -30 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  find ~/.cache/v3compat/dr-$c -name libdynamorio.so -exec grep -l DR_FORCE_RESTART_SIG {} + | grep -q . || { echo "RESULT broken: $n has no hook"; exit 1; }
  arms="$arms $n ${n}nf"
done
modes=${MODES:-"read-r"}
declare -A ok hang wrong
for i in $(seq $N); do for m in $modes; do for a in $arms; do
  if [ $a = native ]; then timeout -s KILL 60 /tmp/forcewin $m 30 >/tmp/o 2>&1; rc=$?
  elif [ ${a%nf} != $a ]; then timeout -s KILL 60 /tmp/${a%nf}/build/inst/bin/v3compat-run -- /tmp/forcewin $m 30 >/tmp/o 2>&1; rc=$?
  else DR_FORCE_RESTART_SIG=10 timeout -s KILL 60 /tmp/$a/build/inst/bin/v3compat-run -- /tmp/forcewin $m 30 >/tmp/o 2>&1; rc=$?; fi
  k=$a.$m
  if [ $rc = 0 ] && grep -q '^PASS' /tmp/o; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
  elif [ $rc = 137 ] || [ $rc = 3 ]; then hang[$k]=$(( ${hang[$k]:-0} + 1 )); echo "== $a $m run $i hang (rc $rc): $(tail -2 /tmp/o | tr '\n' ' ')"
  else wrong[$k]=$(( ${wrong[$k]:-0} + 1 )); echo "== $a $m run $i rc $rc: $(head -3 /tmp/o | tr '\n' ' ')"; fi
done; done; done
for m in $modes; do for a in $arms; do k=$a.$m
  echo "RESULT $a $m: ${ok[$k]:-0}/$N ok, hangs ${hang[$k]:-0}, wrong ${wrong[$k]:-0}"
done; done
