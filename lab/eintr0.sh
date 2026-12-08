#!/bin/bash
# eintr0.sh RUNS name=commit...: `forcewin read-r 1` (one trial a run) natively and under the client built against
# each fork commit, interleaved run by run. A wrong run prints its output, DIAG lines included (diag branches).
# RESULT arm: ok/runs, hangs, wrong; DIAG reasons counted over all runs.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift
M=${MODE:-read-r}
gcc -O2 -o /tmp/forcewin lab/eintr/forcewin.c -lpthread || { echo "RESULT broken: forcewin"; exit 1; }
arms="native"
for e in "$@"; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -40 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  arms="$arms $n"
done
declare -A ok hang wrong
start=$SECONDS
for i in $(seq $N); do for a in $arms; do
  if [ $a = native ]; then timeout -s KILL 60 /tmp/forcewin $M 1 >/tmp/o 2>&1; rc=$?
  else timeout -s KILL 60 /tmp/$a/build/inst/bin/v3compat-run -- /tmp/forcewin $M 1 >/tmp/o 2>&1; rc=$?; fi
  grep '^DIAG' /tmp/o | sed "s/^/$a /" >>/tmp/diag-all
  if [ $rc = 0 ] && grep -q '^PASS' /tmp/o; then ok[$a]=$(( ${ok[$a]:-0} + 1 ))
  elif [ $rc = 137 ] || [ $rc = 3 ]; then hang[$a]=$(( ${hang[$a]:-0} + 1 )); echo "== $a run $i hang (rc $rc):"; head -20 /tmp/o
  else wrong[$a]=$(( ${wrong[$a]:-0} + 1 )); echo "== $a run $i rc $rc:"; head -20 /tmp/o; fi
done; done
echo "seconds $((SECONDS - start))"
for a in $arms; do
  echo "RESULT $a $M: ${ok[$a]:-0}/$N ok, hangs ${hang[$a]:-0}, wrong ${wrong[$a]:-0}"
done
[ -f /tmp/diag-all ] && cp /tmp/diag-all lab-out/ ; [ -f /tmp/diag-all ] && awk '{print $1, "reason", $10}' /tmp/diag-all | sort | uniq -c | sed 's/^/RESULT diag /'
true
