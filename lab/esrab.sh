#!/bin/bash
# esrab.sh ROUNDS N: the exit hang of DynamoRIO alone and the empty client, base pin (lab/basepin.sh) against this
# branch's, with the client, interleaved per round: thread_exit 64 300 (timeout 60 s) and 1,000 threads (timeout 150 s).
# A run alive past its dump time is dumped (thread states, then gdb backtraces of every thread) for the first 2 per arm and scenario. RESULT per arm: bad, hangs, slowest.
. lab/basepin.sh
grep -m1 "model name" /proc/cpuinfo; nproc
R=${1:-4}; N=${2:-25}
drdir() { echo $HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' $1/cmake/FetchDynamoRIO.cmake); }
O="-no_enable_reset -no_ignore_syscalls"
declare -A PRE
for v in base fix; do
  [ $v = base ] && src=/tmp/base || src=.
  DR=$(drdir $src); echo "$v DynamoRIO $DR"
  cmake -S lab/nullclient -B /tmp/null-$v -DDynamoRIO_DIR=$DR/cmake >/dev/null && cmake --build /tmp/null-$v >/dev/null || exit 1
  PRE[dr.$v]="$DR/bin64/drrun $O --"; PRE[null.$v]="$DR/bin64/drrun $O -c /tmp/null-$v/libnull.so --"
  PRE[client.$v]="$src/build/inst/bin/v3compat-run --"
done
DBG=$(drdir .)/lib64/release/libdynamorio.so.debug
ARMS="dr.base dr.fix null.base null.fix client.base client.fix"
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
  pid=$!; t=0; dumped=0
  while kill -0 $pid 2>/dev/null && [ $t -lt $((to * 5)) ]; do
    sleep 0.2; t=$((t+1))
    if [ $t = $((at * 5)) ] && kill -0 $pid 2>/dev/null; then
      k=$arm.$scen; d=${dumps[$k]:-0}
      if [ $d -lt 2 ]; then dumps[$k]=$((d+1)); dump $pid lab-out/hang/$k.$((d+1)).a.txt; sleep 5; kill -0 $pid 2>/dev/null && dump $pid lab-out/hang/$k.$((d+1)).b.txt; cp /tmp/esr.err lab-out/hang/$k.$((d+1)).err; cp /tmp/esr.out lab-out/hang/$k.$((d+1)).out; fi
    fi
  done
  if kill -0 $pid 2>/dev/null; then kill -9 $pid; wait $pid 2>/dev/null; rc=137; else wait $pid; rc=$?; fi
  echo "@@RUN $arm $scen rc=$rc ms=$(( ($(date +%s%N) - st) / 1000000 )) $(tail -1 /tmp/esr.out)"
}
for r in $(seq $R); do
  for i in $(seq $N); do for arm in $ARMS; do one $arm te64 60 45 64 300; done; done
  for i in $(seq $((N / 5))); do for arm in $ARMS; do one $arm te1k 150 100 1000 2000; done; done
done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'PY'
import sys, re, collections
runs = collections.defaultdict(list)
for l in open(sys.argv[1]):
    m = re.match(r'@@RUN (\S+) (\S+) rc=(\d+) ms=(\d+)', l)
    if m: runs[m[2], m[1]].append((int(m[3]), int(m[4])))
for (scen, arm), v in sorted(runs.items()):
    bad = [r for r in v if r[0] != 3]; ms = sorted(r[1] for r in v)
    print(f'RESULT {scen} {arm}: {len(bad)} of {len(v)} bad (hang {sum(r[0] == 137 for r in v)}; codes {sorted(set(r[0] for r in bad))}); ms median {ms[len(ms)//2]}, p90 {ms[len(ms)*9//10]}, max {ms[-1]}, >10s {sum(m > 10000 for m in ms)}')
PY
