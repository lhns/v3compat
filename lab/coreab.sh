#!/bin/bash
# coreab.sh N ARM=COMMIT...: whose thread dumps the core when an app thread dies of a fault while threads start (te_sig
# pre), with and without a vfork child alive, natively and on DynamoRIO alone and the client built on each fork COMMIT,
# interleaved. Natively the core comes from the faulting thread (app code; libc for abort). texclass.py names it.
grep -m1 "model name" /proc/cpuinfo; uname -r; nproc
N=${1:-10}; shift
sudo apt-get install -y -qq elfutils >/dev/null 2>&1
declare -A RUN DBG; ARMS="native"; RUN[native]=""; DBG[native]=-
for e in "$@"; do
  n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/$n -B /tmp/$n/build >/dev/null && cmake --build /tmp/$n/build -j >/dev/null || { echo "arm $n failed to build"; exit 1; }
  DR=$HOME/.cache/v3compat/dr-$c
  RUN[$n.dr]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; DBG[$n.dr]=$DR/lib64/release/libdynamorio.so.debug
  RUN[$n.client]="/tmp/$n/build/inst/bin/v3compat-run --"; DBG[$n.client]=${DBG[$n.dr]}
  ARMS="$ARMS $n.dr $n.client"
done
echo "arms: $ARMS"
gcc -O2 -pthread lab/te_sig.c -o /tmp/te_sig || exit 1
CD=/tmp/ca-core; mkdir -p $CD lab-out/keep; sudo sysctl -q kernel.core_pattern="$CD/core.%p"
declare -A kept
one() { # arm scen args...
  arm=$1 scen=$2; shift 2
  rm -f $CD/core.*
  timeout -s KILL 60 bash -c "ulimit -c unlimited; exec \"\$@\"" _ ${RUN[$arm]} /tmp/te_sig "$@" >/tmp/ca.out 2>/tmp/ca.err
  rc=$?
  c=$(ls $CD/core.* 2>/dev/null | head -1); cls="CLS none"
  if [ -n "$c" ]; then
    cls=$(python3 lab/texclass.py $c /tmp/te_sig ${DBG[$arm]} /tmp/ca.err /tmp/ca.out | head -1)
    k=${kept[$arm.$scen]:-0}
    if [ $k -lt 2 ]; then
      kept[$arm.$scen]=$((k + 1)); f=lab-out/keep/$arm.$scen.$((k + 1))
      echo "$cls" > $f.txt; cp /tmp/ca.err $f.err
      gdb -q -batch -c $c /tmp/te_sig -ex 'p $_siginfo' -ex 'bt 12' -ex 'info threads' >> $f.txt 2>&1
    fi
  fi
  rm -f $CD/core.*
  echo "@@RUN $arm $scen rc=$rc $cls"
}
for i in $(seq $N); do
  for kind in segv ill fpe bus abrt ksegv; do for a in $ARMS; do one $a $kind.pre 64 300 pre $kind; done; done
  for kind in segv ill fpe abrt ksegv; do for a in $ARMS; do one $a $kind.pre.vfork 64 300 pre $kind vfork; done; done
done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'EOF'
import sys, re, collections
c = collections.Counter(); runs = collections.Counter()
for l in open(sys.argv[1]):
    m = re.match(r'@@RUN (\S+) (\S+) rc=(\S+) CLS (.*)', l)
    if not m: continue
    arm, scen, rc, cls = m.groups(); runs[arm, scen] += 1
    d = dict(kv.split('=', 1) for kv in cls.split() if '=' in kv)
    w = d.get('where', 'none')
    w = re.sub(r'\+0x[0-9a-f]+$', '', w)
    c[arm, scen, f'rc={rc} {w}'] += 1
for (arm, scen), n in sorted(runs.items(), key=lambda x: (x[0][1], x[0][0])):
    for (a, s, k), v in sorted(c.items()):
        if (a, s) == (arm, scen): print(f'RESULT {scen} {arm}: {v} of {n} {k}')
EOF
