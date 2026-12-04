#!/bin/bash
# refab.sh N ARM=COMMIT...: test/refuse_flush.c under the client built on each fork COMMIT, N runs per kind and arm,
# interleaved: a refusal (rdpid from the block event, bad from the SIGILL) while threads flush must exit 86. A run alive
# after 50 s is a hang: each thread's kernel stack and procdump.py are kept, then it is killed (rc=hang).
grep -m1 "model name" /proc/cpuinfo; uname -r; nproc
N=${1:-50}; shift
sudo apt-get install -y -qq elfutils >/dev/null 2>&1
sudo sysctl -q kernel.yama.ptrace_scope=0
declare -A RUN DBG; ARMS=""
for e in "$@"; do
  n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/$n -B /tmp/$n/build >/dev/null && cmake --build /tmp/$n/build -j >/dev/null || { echo "arm $n failed to build"; exit 1; }
  RUN[$n]="/tmp/$n/build/inst/bin/v3compat-run --"; DBG[$n]=$HOME/.cache/v3compat/dr-$c/lib64/release/libdynamorio.so.debug
  ARMS="$ARMS $n"
done
echo "arms:$ARMS"
gcc -O2 -pthread test/refuse_flush.c -o /tmp/refuse_flush || exit 1
mkdir -p lab-out/keep
tree() { local p=$1; echo $p; for c in $(pgrep -P $p); do tree $c; done; }
one() { # arm kind
  ( exec ${RUN[$1]} /tmp/refuse_flush $2 8 200 ) >/tmp/rf.out 2>/tmp/rf.err &
  pid=$!
  for i in $(seq 500); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
  if kill -0 $pid 2>/dev/null; then
    { for p in $(tree $pid); do
        for t in /proc/$p/task/*; do
          echo "== kstack ${t##*/} $(cut -d' ' -f3 $t/stat 2>/dev/null) syscall=$(cat $t/syscall 2>/dev/null)"
          sudo cat $t/stack 2>/dev/null | head -12
        done
        sudo DRDBG=${DBG[$1]} python3 lab/procdump.py $p
      done; cat /tmp/rf.err; } > lab-out/keep/hang.$1.$2.$pid.txt 2>&1
    for p in $(tree $pid); do kill -9 $p 2>/dev/null; done
    wait $pid; rc=hang
  else
    wait $pid; rc=$?
  fi
  [ "$rc" != 86 ] && [ "$rc" != hang ] && cp /tmp/rf.err lab-out/keep/wrong.$1.$2.$RANDOM.txt
  echo "@@RUN $1 $2 rc=$rc"
}
for i in $(seq $N); do for kind in rdpid bad; do for a in $ARMS; do one $a $kind; done; done; done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'EOF'
import sys, re, collections
c = collections.defaultdict(collections.Counter)
for l in open(sys.argv[1]):
    m = re.match(r'@@RUN (\S+) (\S+) rc=(\S+)', l)
    if m: c[m[1] + ' ' + m[2]][m[3]] += 1
for k in sorted(c):
    print(f'RESULT {k}: ' + ', '.join(f'{v} rc={rc}' for rc, v in sorted(c[k].items())) + f' of {sum(c[k].values())}')
EOF
