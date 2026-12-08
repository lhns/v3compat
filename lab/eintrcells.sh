#!/bin/bash
# eintrcells.sh "CELL..." name=commit...: each CELL is prog:mode:trials:runs (prog forcewin or reroute; mode "-" for
# none). Natively and under the client built against each fork commit, interleaved run by run within a cell.
# RESULT arm cell: ok/runs, hangs, wrong.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
cells=$1; shift
for p in forcewin reroute; do gcc -O2 -o /tmp/$p lab/eintr/$p.c -lpthread || { echo "RESULT broken: $p"; exit 1; }; done
arms="native"
for e in "$@"; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -40 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  arms="$arms $n"
done
declare -A ok hang wrong
start=$SECONDS
for cell in $cells; do IFS=: read -r p m t N <<<"$cell"; args="$m $t"; [ "$m" = - ] && args="$t"
  for i in $(seq $N); do for a in $arms; do
    if [ $a = native ]; then timeout -s KILL 120 /tmp/$p $args >/tmp/o 2>&1; rc=$?
    else timeout -s KILL 120 /tmp/$a/build/inst/bin/v3compat-run -- /tmp/$p $args >/tmp/o 2>&1; rc=$?; fi
    k=$a.$cell
    if [ $rc = 0 ] && grep -q '^PASS' /tmp/o; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
    elif [ $rc = 137 ] || [ $rc = 3 ]; then hang[$k]=$(( ${hang[$k]:-0} + 1 )); echo "== $a $cell run $i hang (rc $rc): $(head -3 /tmp/o | tr '\n' ' ')"
    else wrong[$k]=$(( ${wrong[$k]:-0} + 1 )); echo "== $a $cell run $i rc $rc: $(head -3 /tmp/o | tr '\n' ' ')"; fi
  done; done
done
echo "seconds $((SECONDS - start))"
for cell in $cells; do N=${cell##*:}; for a in $arms; do k=$a.$cell
  echo "RESULT $a $cell: ${ok[$k]:-0}/$N ok, hangs ${hang[$k]:-0}, wrong ${wrong[$k]:-0}"
done; done
true
