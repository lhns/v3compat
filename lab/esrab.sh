#!/bin/bash
# esrab.sh ROUNDS N: the exit hang of DynamoRIO alone and the empty client, per fork version of VERS (lab/basepin.sh)
# and runner of KINDS (dr, null, client), interleaved per round. SCENS: te64 (thread_exit 64 300, timeout 60 s, N
# runs) and te1k (1,000 threads, timeout 150 s, N/5 runs). A run alive past DUMPAT seconds (default 45 and 100) is
# dumped (thread states, then gdb backtraces of every thread) for the first 2 per arm and scenario. A run's
# @@SQUELCH lines (diag build) are counted. RESULT per arm: bad, hangs, times, squelches.
. lab/basepin.sh
grep -m1 "model name" /proc/cpuinfo; nproc
R=${1:-4}; N=${2:-25}; KINDS=${KINDS:-dr null client}; SCENS=${SCENS:-te64 te1k}
O="-no_enable_reset -no_ignore_syscalls"
declare -A PRE
ARMS=""
for v in $VERS; do
  src=$(srcdir $v); DR=$(drdir $src); echo "$v DynamoRIO $DR"
  cmake -S lab/nullclient -B /tmp/null-$v -DDynamoRIO_DIR=$DR/cmake >/dev/null && cmake --build /tmp/null-$v >/dev/null || exit 1
  PRE[dr.$v]="$DR/bin64/drrun $O --"; PRE[null.$v]="$DR/bin64/drrun $O -c /tmp/null-$v/libnull.so --"
  PRE[client.$v]="$src/build/inst/bin/v3compat-run --"
done
for k in $KINDS; do for v in $VERS; do ARMS="$ARMS $k.$v"; done; done
DBG=$(drdir .)/lib64/release/libdynamorio.so.debug
mkdir -p lab-out/hang; declare -A dumps
dump() { # dump PID FILE
  { echo "== $(date +%T.%N) process $1"; ps -L -o lwp,stat,wchan:32 -p $1 | awk 'NR>1 {print $2, $3}' | sort | uniq -c | sort -rn
    for t in /proc/$1/task/*; do echo "$(basename $t) $(cat $t/syscall 2>/dev/null | cut -d' ' -f1)"; done | awk '{print $2}' | sort | uniq -c
    base=$(awk '/libdynamorio.so/ {split($1,a,"-"); print "0x" a[1]; exit}' /proc/$1/maps)
    args=(); [ -n "$base" ] && args=(-ex "add-symbol-file $DBG -o $(printf '0x%x' $((base - 0x71000000)))")
    sudo timeout 60 gdb -q -batch -p $1 "${args[@]}" -ex 'thread apply all bt 14' 2>&1 | grep -E '^(Thread|#)' > /tmp/bt.txt
    echo "== backtraces: $(grep -c ^Thread /tmp/bt.txt) threads; frames 0-5 per thread, counted"
    awk '/^Thread/ {if (s) print s; s=""} /^#[0-5] / {f=$0; sub(/^#[0-9]+ +(0x[0-9a-f]+ in )?/, "", f); sub(/ \(.*/, "", f); s=s " < " f} END {print s}' /tmp/bt.txt | sort | uniq -c | sort -rn | head -30
    echo "== first 6 threads in full"; awk '/^Thread/ {n++} n<=6' /tmp/bt.txt
  } > $2 2>&1
}
one() { # one ARM SCEN TIMEOUT DUMPAT ARGS...
  arm=$1 scen=$2 to=$3 at=$4; shift 4
  st=$(date +%s%N)
  ${PRE[$arm]} build/test/thread_exit "$@" >/tmp/esr.out 2>/tmp/esr.err </dev/null &
  pid=$!; t=0
  while kill -0 $pid 2>/dev/null && [ $t -lt $((to * 5)) ]; do
    sleep 0.2; t=$((t+1))
    if [ $t = $((at * 5)) ] && kill -0 $pid 2>/dev/null; then
      k=$arm.$scen; d=${dumps[$k]:-0}
      if [ $d -lt 2 ]; then dumps[$k]=$((d+1)); dump $pid lab-out/hang/$k.$((d+1)).a.txt; sleep 5; kill -0 $pid 2>/dev/null && dump $pid lab-out/hang/$k.$((d+1)).b.txt; cp /tmp/esr.err lab-out/hang/$k.$((d+1)).err; cp /tmp/esr.out lab-out/hang/$k.$((d+1)).out; fi
    fi
  done
  if kill -0 $pid 2>/dev/null; then kill -9 $pid; wait $pid 2>/dev/null; rc=137; else wait $pid; rc=$?; fi
  sq=$(grep -c '^@@SQUELCH' /tmp/esr.err); sql=$(grep -c '^@@SQUELCH.*safe_read=1 initexit_locked=1' /tmp/esr.err)
  echo "@@RUN $arm $scen rc=$rc ms=$(( ($(date +%s%N) - st) / 1000000 )) sq=$sq sqlocked=$sql $(tail -1 /tmp/esr.out)"
  grep -m3 '^@@SQUELCH' /tmp/esr.err
}
for r in $(seq $R); do
  case " $SCENS " in *" te64 "*) for i in $(seq $N); do for arm in $ARMS; do one $arm te64 60 ${DUMPAT:-45} 64 300; done; done;; esac
  case " $SCENS " in *" te1k "*) for i in $(seq $((N / 5))); do for arm in $ARMS; do one $arm te1k 150 ${DUMPAT:-100} 1000 2000; done; done;; esac
done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'PY'
import sys, re, collections
runs = collections.defaultdict(list)
for l in open(sys.argv[1]):
    m = re.match(r'@@RUN (\S+) (\S+) rc=(\d+) ms=(\d+) sq=(\d+) sqlocked=(\d+)', l)
    if m: runs[m[2], m[1]].append((int(m[3]), int(m[4]), int(m[5]), int(m[6])))
for (scen, arm), v in sorted(runs.items()):
    bad = [r for r in v if r[0] != 3]; ms = sorted(r[1] for r in v)
    hangs = [r for r in v if r[0] == 137]
    print(f'RESULT {scen} {arm}: {len(bad)} of {len(v)} bad (hang {len(hangs)}; codes {sorted(set(r[0] for r in bad))}); '
          f'ms median {ms[len(ms)//2]}, p90 {ms[len(ms)*9//10]}, max {ms[-1]}, >10s {sum(m > 10000 for m in ms)}; '
          f'squelch runs {sum(r[2] > 0 for r in v)} (of them hangs {sum(r[2] > 0 for r in hangs)}), '
          f'squelched in locked safe read {sum(r[3] > 0 for r in v)} (of them hangs {sum(r[3] > 0 for r in hangs)})')
PY
