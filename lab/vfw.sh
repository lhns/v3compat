#!/bin/bash
# vfw.sh N [KINDS]: the vfork window. te_sig with a vfork child alive (an app thread dies of KIND while threads start,
# pre, or 1 ms after main's _exit(3), post), natively, base (/tmp/base, origin/main's pin), fix (this branch's pin) and
# diag (DIAG, the fix with markers, built here), interleaved. A run alive after 120 s is a hang: the first per arm and
# scenario has every thread of the process and its children dumped at 25 s and 100 s (procdump.py, real symbols). After
# each run any te_sig left (a vfork child that outlived its parent) is a stuck child: dumped, then killed. Runs whose
# status differs from native keep their stderr (diag: the markers) for the first few.
grep -m1 "model name" /proc/cpuinfo
N=${1:-10}; KINDS=${2:-segv abrt ill ksegv}
DIAG=${DIAG:?fork commit with markers}
git worktree add -q /tmp/diag HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $DIAG)/" /tmp/diag/cmake/FetchDynamoRIO.cmake
cmake -S /tmp/diag -B /tmp/diag/build >/dev/null && cmake --build /tmp/diag/build -j >/dev/null || exit 1
pin() { sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' $1/cmake/FetchDynamoRIO.cmake; }
dbg() { echo $HOME/.cache/v3compat/dr-$(pin $1)/lib64/release/libdynamorio.so.debug; }
declare -A RUN=([native]="" [base]="/tmp/base/build/inst/bin/v3compat-run --" [fix]="build/inst/bin/v3compat-run --" [diag]="/tmp/diag/build/inst/bin/v3compat-run --")
declare -A DBG=([native]=- [base]=$(dbg /tmp/base) [fix]=$(dbg .) [diag]=$(dbg /tmp/diag))
for a in base fix diag; do ls -l ${DBG[$a]} || echo "no debug file for $a"; done
sudo apt-get install -y -qq binutils >/dev/null 2>&1
gcc -O2 -pthread lab/te_sig.c -o /tmp/te_sig || exit 1
mkdir -p lab-out/hang lab-out/err lab-out/stuck; declare -A dumps kept
dumpall() {  # dumpall PID FILE ARM
  { echo "== process $1 at $(date +%s.%N)"; ps -L -o pid,lwp,stat,wchan:32,cmd -p $1
    sudo DRDBG=${DBG[$3]} python3 lab/procdump.py $1
    for c in $(pgrep -P $1); do echo "== child $c"; ps -L -o pid,lwp,stat,wchan:32,cmd -p $c; sudo DRDBG=${DBG[$3]} python3 lab/procdump.py $c; done
  } >> $2 2>&1
}
want() { case $1 in *.post) echo 3;; segv.pre|ksegv.pre) echo 139;; abrt.pre) echo 134;; ill.pre) echo 132;; bus.pre) echo 135;; fpe.pre) echo 136;; esac; }
for r in $(seq $N); do for kind in $KINDS; do for when in pre post; do for arm in native base fix diag; do
  s=$kind.$when; k=$arm.$s
  ${RUN[$arm]} /tmp/te_sig 64 300 $when $kind vfork >/dev/null 2>/tmp/vf.err &
  pid=$!; t=0; d=${dumps[$k]:-0}
  while kill -0 $pid 2>/dev/null && [ $t -lt 1200 ]; do
    sleep 0.1; t=$((t+1))
    if [ $d = 0 ] && { [ $t = 250 ] || [ $t = 1000 ]; } && kill -0 $pid 2>/dev/null; then dumpall $pid lab-out/hang/$k.txt $arm; fi
  done
  if kill -0 $pid 2>/dev/null; then
    rc=hang; dumps[$k]=1; cp /tmp/vf.err lab-out/hang/$k.err
    pkill -9 -P $pid; kill -9 $pid; wait $pid 2>/dev/null
  else
    wait $pid; rc=$?
  fi
  sleep 0.1
  left=$(pgrep -x te_sig | tr '\n' ' ')
  if [ -n "$left" ]; then
    rc="$rc+stuck"; f=lab-out/stuck/$k.txt
    [ -e $f ] || for p in $left; do dumpall $p $f $arm; done
    pkill -9 -x te_sig; sleep 0.2
  fi
  if [ $arm != native ] && [ "$rc" != "$(want $s)" ]; then
    n=${kept[$k]:-0}; if [ $n -lt 4 ]; then kept[$k]=$((n + 1)); cp /tmp/vf.err lab-out/err/$k.$((n + 1)).err; fi
  fi
  [ $arm = diag ] && echo "@@M $s rc=$rc $(grep -o '^@@D [0-9]* [a-z_]*' /tmp/vf.err | awk '{print $3}' | sort | uniq -c | awk '{printf "%s:%s ", $2, $1}')"
  echo "@@VF $arm $s $rc"
done; done; done; done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'EOF'
import sys, collections
c = collections.Counter(); n = collections.Counter()
for l in open(sys.argv[1]):
    p = l.split()
    if p and p[0] == '@@VF': n[p[2], p[1]] += 1; c[p[2], p[1], p[3]] += 1
for (s, a), t in sorted(n.items()):
    print(f'RESULT {s} {a}: ' + ', '.join(f'{v} rc={k}' for (s2, a2, k), v in sorted(c.items()) if (s2, a2) == (s, a)) + f' of {t}')
EOF
