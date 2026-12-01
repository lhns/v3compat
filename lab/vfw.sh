#!/bin/bash
# vfw.sh N [KINDS]: the vfork window. te_sig with a vfork child alive (an app thread dies of KIND while threads start,
# pre, or 1 ms after main's _exit(3), post), per arm of lab/arms.sh, interleaved. Status per arm and scenario: a run
# alive after 120 s is a hang (the first per arm and scenario dumped at 100 s with real symbols, lab/procdump.py). A te_sig
# left after the process ended is a vfork child that outlived it: waited for up to 60 s ("late" if it then ended,
# "stuck" if not: dumped, then killed). Natively the child ends within 20 ms. Runs whose status differs from native
# keep their stderr for the first few.
grep -m1 "model name" /proc/cpuinfo
N=${1:-10}; KINDS=${2:-segv abrt ill ksegv}
source lab/arms.sh
sudo apt-get install -y -qq binutils >/dev/null 2>&1
gcc -O2 -pthread ${SRC:-lab/te_sig.c} -o /tmp/te_sig || exit 1
mkdir -p lab-out/hang lab-out/err lab-out/stuck; declare -A dumps kept
dumpall() {  # dumpall PID FILE ARM
  { echo "== process $1 at $(date +%s.%N)"; ps -L -o pid,lwp,stat,wchan:32,cmd -p $1
    sudo DRDBG=${DBG[$3]} python3 lab/procdump.py $1
    for c in $(pgrep -P $1); do echo "== child $c"; ps -L -o pid,lwp,stat,wchan:32,cmd -p $c; sudo DRDBG=${DBG[$3]} python3 lab/procdump.py $c; done
  } >> $2 2>&1
}
want() { case $1 in *.post) echo 3;; segv.pre|ksegv.pre) echo 139;; abrt.pre) echo 134;; ill.pre) echo 132;; bus.pre) echo 135;; fpe.pre) echo 136;; esac; }
for r in $(seq $N); do for kind in $KINDS; do for when in ${WHENS:-pre post}; do for arm in ${ONLY:-$ARMS}; do
  s=$kind.$when; k=$arm.$s
  TE_STAMP=1 ${RUN[$arm]} /tmp/te_sig 64 300 $when $kind ${VMODE:-vfork} >/dev/null 2>/tmp/vf.err &
  pid=$!; t=0
  while kill -0 $pid 2>/dev/null && [ $t -lt 1200 ]; do
    sleep 0.1; t=$((t+1))
    if [ -z "${dumps[$k]}" ] && [ $t = 1000 ] && kill -0 $pid 2>/dev/null; then dumpall $pid lab-out/hang/$k.txt $arm; fi
  done
  if kill -0 $pid 2>/dev/null; then
    rc=hang; dumps[$k]=1; cp /tmp/vf.err lab-out/hang/$k.err
    pkill -9 -P $pid; kill -9 $pid; wait $pid 2>/dev/null
  else
    wait $pid; rc=$?
  fi
  w=0
  while pgrep -x te_sig >/dev/null && [ $w -lt 600 ]; do sleep 0.1; w=$((w+1)); done
  left=$(pgrep -x te_sig | tr '\n' ' ')
  if [ -n "$left" ]; then
    rc="$rc+stuck"; f=lab-out/stuck/$k.txt
    [ -e $f ] || for p in $left; do dumpall $p $f $arm; done
    pkill -9 -x te_sig; sleep 0.2
  elif [ $w -gt 3 ]; then
    rc="$rc+late"; echo "@@LATE $k $((w * 100)) ms"
  fi
  if [ $arm != native ] && [ "$rc" != "$(want $s)" ]; then
    n=${kept[$k]:-0}; if [ $n -lt 8 ]; then kept[$k]=$((n + 1)); cp /tmp/vf.err lab-out/err/$k.$((n + 1)).err; fi
  fi
  e=$(sed -n 's/^@@T exit //p' /tmp/vf.err); f=$(sed -n 's/^@@T fault //p' /tmp/vf.err)
  [ -n "$e" ] && [ -n "$f" ] && echo "@@STAMP $k rc=$rc fault-minus-exit=$(( (f - e) / 1000 ))us"
  [ -z "$e$f" ] || [ -n "$e" ] && [ -n "$f" ] || echo "@@STAMP $k rc=$rc exit=${e:-none} fault=${f:-none}"
  grep '^@@W' /tmp/vf.err | sed "s/^@@W/@@WAKE $k rc=$rc/"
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
grep '^@@WAKE' lab-out/runs.txt | awk '{print $2, $4, $5, $6}' | sort | uniq -c | sed 's/^/RESULT wake /'
grep '^@@LATE' lab-out/runs.txt | sed 's/^@@LATE/RESULT late/' | head -20
