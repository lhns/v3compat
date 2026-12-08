#!/bin/bash
# forceab.sh RUNS BASE FIX: lab/eintr/forcewin in each mode (30 trials a run) natively and under the client built
# against two lab fork commits carrying the DR_FORCE_RESTART_SIG hook, set to SIGUSR1: every syscall restart DR
# sets up gets a handled signal in the window before the syscall is re-entered. basenf and fixnf: the same builds without the hook. RESULT arm mode: ok/runs, hangs, wrong.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift
gcc -O2 -o /tmp/forcewin lab/eintr/forcewin.c -lpthread || { echo "RESULT broken: forcewin"; exit 1; }
for e in base=$1 fix=$2; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -30 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
done
modes=${MODES:-"susp susp-r sleep sleep-r read read-r"}
declare -A ok hang wrong
for i in $(seq $N); do for m in $modes; do for a in native base fix basenf fixnf; do
  if [ $a = native ]; then timeout -s KILL 60 /tmp/forcewin $m 30 >/tmp/o 2>&1; rc=$?
  elif [ ${a%nf} != $a ]; then timeout -s KILL 60 /tmp/${a%nf}/build/inst/bin/v3compat-run -- /tmp/forcewin $m 30 >/tmp/o 2>&1; rc=$?
  else DR_FORCE_RESTART_SIG=10 timeout -s KILL 60 /tmp/$a/build/inst/bin/v3compat-run -- /tmp/forcewin $m 30 >/tmp/o 2>&1; rc=$?; fi
  k=$a.$m
  if [ $rc = 0 ] && grep -q '^PASS' /tmp/o; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
  elif [ $rc = 137 ] || [ $rc = 3 ]; then hang[$k]=$(( ${hang[$k]:-0} + 1 )); [ $i -le 2 ] && echo "== $a $m run $i hang (rc $rc): $(tail -2 /tmp/o | tr '\n' ' ')"
  else wrong[$k]=$(( ${wrong[$k]:-0} + 1 )); { [ $i -le 2 ] || [ ${a#fix} != $a ] || [ $m = read-r ]; } && echo "== $a $m run $i rc $rc: $(head -3 /tmp/o | tr '\n' ' ')"; fi
done; done; done
for m in $modes; do for a in native base fix basenf fixnf; do k=$a.$m
  echo "RESULT $a $m: ${ok[$k]:-0}/$N ok, hangs ${hang[$k]:-0}, wrong ${wrong[$k]:-0}"
done; done
