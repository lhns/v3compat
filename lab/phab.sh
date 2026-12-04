#!/bin/bash
# phab.sh N ARM=COMMIT...: the post-cell hang, DynamoRIO alone and the empty client built on each fork COMMIT,
# interleaved: te_sig segv and ksegv post, with and without vfork, TE_POSTMS (1) ms. A run alive after 50 s is a hang
# (its threads' kernel state is kept, then it is killed); every run must exit 3 or, as the race allows at 1 ms, with
# the fault's signal.
grep -m1 "model name" /proc/cpuinfo; uname -r; nproc
N=${1:-100}; shift; export TE_POSTMS=${TE_POSTMS:-1}
declare -A RUN; ARMS=""
for e in "$@"; do
  n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/$n -B /tmp/$n/build >/dev/null && cmake --build /tmp/$n/build -j >/dev/null || { echo "arm $n failed to build"; exit 1; }
  DR=$HOME/.cache/v3compat/dr-$c
  cmake -S lab/nullclient -B /tmp/null-$n -DDynamoRIO_DIR=$DR/cmake >/dev/null && cmake --build /tmp/null-$n >/dev/null || exit 1
  RUN[$n.dr]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls --"
  RUN[$n.null]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls -c /tmp/null-$n/libnull.so --"
  ARMS="$ARMS $n.dr $n.null"
done
echo "arms:$ARMS"
gcc -O2 -pthread lab/te_sig.c -o /tmp/te_sig || exit 1
mkdir -p lab-out/keep
tree() { local p=$1; echo $p; for c in $(pgrep -P $p); do tree $c; done; }
one() { # arm scen args...
  arm=$1 scen=$2; shift 2
  ( exec ${RUN[$arm]} /tmp/te_sig "$@" ) >/dev/null 2>/tmp/ph.err &
  pid=$!
  for i in $(seq 500); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
  if kill -0 $pid 2>/dev/null; then
    { for p in $(tree $pid); do for t in /proc/$p/task/*; do
        echo "== kstack ${t##*/} $(cut -d' ' -f3 $t/stat 2>/dev/null) syscall=$(cat $t/syscall 2>/dev/null)"
        sudo cat $t/stack 2>/dev/null | head -8; done; done; cat /tmp/ph.err; } > lab-out/keep/hang.$arm.$scen.$pid.txt 2>&1
    for p in $(tree $pid); do kill -9 $p 2>/dev/null; done
    wait $pid; rc=hang
  else
    wait $pid; rc=$?
  fi
  echo "@@RUN $arm $scen rc=$rc"
}
for i in $(seq $N); do
  for kind in segv ksegv; do for v in "" vfork; do for a in $ARMS; do
    one $a $kind.post${v:+.$v} 64 300 post $kind $v; done; done; done
done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'EOF'
import sys, re, collections
c = collections.defaultdict(collections.Counter)
for l in open(sys.argv[1]):
    m = re.match(r'@@RUN (\S+) (\S+) rc=(\S+)', l)
    if m: c[m[1]][m[3]] += 1; c[m[1] + ' ' + m[2]][m[3]] += 1
for k in sorted(c):
    print(f'RESULT {k}: ' + ', '.join(f'{v} rc={rc}' for rc, v in sorted(c[k].items())) + f' of {sum(c[k].values())}')
EOF
