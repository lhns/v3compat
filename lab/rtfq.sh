#!/bin/bash
# rtfq.sh N ARM=COMMIT...: test/rt_fatal_fullq.c (a real-time signal kills the program at a full signal queue: the
# parent must see it killed by the signal) under the client built on each fork COMMIT, and natively, N runs per variant
# and arm, interleaved. Prints RESULT per arm and variant: how many runs ended as signaled / exited 128+sig / other.
grep -m1 "model name" /proc/cpuinfo; uname -r; nproc
N=${1:-200}; shift
declare -A RUN; ARMS="native"; RUN[native]=""
for e in "$@"; do
  n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/$n -B /tmp/$n/build >/dev/null && cmake --build /tmp/$n/build -j >/dev/null || { echo "arm $n failed to build"; exit 1; }
  RUN[$n]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n"
done
echo "arms:$ARMS"
gcc -O2 -pthread test/rt_fatal_fullq.c -o /tmp/rtfq || exit 1
mkdir -p lab-out/keep
for i in $(seq $N); do for v in main thread tgkill; do for a in $ARMS; do
  timeout 90 ${RUN[$a]} /tmp/rtfq $v >/tmp/rtfq.out 2>/tmp/rtfq.err; rc=$?
  st=$(grep -m1 -oE 'status 0x[0-9a-f]+ \((exited|signaled)\)' /tmp/rtfq.out | cut -d' ' -f2-)
  echo "@@RUN $a $v rc=$rc ${st:-none}"
  [ "$rc" != 0 ] && [ -s /tmp/rtfq.err ] && cp /tmp/rtfq.err lab-out/keep/err.$a.$v.$i.txt
  [ "$rc" != 0 ] && cp /tmp/rtfq.out lab-out/keep/out.$a.$v.$i.txt
done; done; done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'EOF'
import sys, re, collections
c = collections.defaultdict(collections.Counter)
for l in open(sys.argv[1]):
    m = re.match(r'@@RUN (\S+) (\S+) (rc=\S+ .*)', l.rstrip())
    if m: c[m[1] + ' ' + m[2]][m[3]] += 1
for k in sorted(c):
    print(f'RESULT {k}: ' + ', '.join(f'{v} x {r}' for r, v in sorted(c[k].items())) + f' of {sum(c[k].values())}')
EOF
