#!/bin/bash
# exitstall.sh N [ARMS]: vfork-group-end's `post abrt` (test/group_end.c, 64 threads churning, a vfork child, abort()
# TE_POSTMS after main's go) N times per arm, interleaved, with lab/exitstall.bt tracing main from its last stdout
# write to its exit_group. Arms: c20 the client (the ctest case), c1000 the client with the abort 1 s late (main's
# delay uncensored), n20 native; b20/b1000 the client built from origin/main in /tmp/base (ab parts). A q suffix
# (c20q) runs without TE_STAMP, as ctest does; xCAP (c10x128) sets the churning threads; o is c with $OPTS in
# V3COMPAT_DR_OPTS. NOTRACE=1: no bpftrace, only the statuses.
# A w suffix after q (c2qwx128) sets TE_CSW=1: the faulter logs main's context switches over its sleep (@@C).
# A kK part before xCAP (c5qk128x128) sets TE_K=K: main runs K never-run functions between go and _exit.
# Every non-3 run keeps its stderr as lab-out/err-ARM-I.txt.
# lab/exitstall.py turns the trace into RESULT lines.
grep -m1 "model name" /proc/cpuinfo; uname -r; nproc
ulimit -c 0
[ -z "$NOTRACE" ] && { sudo apt-get install -y -qq bpftrace >/dev/null 2>&1; bpftrace --version; }
N=$1; ARMS=${2:-c20 n20}
DRC=$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' cmake/FetchDynamoRIO.cmake)
DBG=$HOME/.cache/v3compat/dr-$DRC/lib64/release/libdynamorio.so.debug
echo "DynamoRIO $DRC"; ls -l "$DBG"
mkdir -p lab-out
if [ -z "$NOTRACE" ]; then
  sudo BPFTRACE_MAP_KEYS_MAX=65536 bpftrace lab/exitstall.bt > lab-out/bt.txt 2> lab-out/bt.err &
  for w in $(seq 120); do grep -q '@@B ready' lab-out/bt.txt 2>/dev/null && break; sleep 1; done
  grep -q '@@B ready' lab-out/bt.txt || { echo "RESULT bpftrace did not start"; cat lab-out/bt.err; exit 1; }
fi
: > lab-out/runs.txt
# kK arms: main's cost for the K new functions under the client (TE_KCAL, abort 1 s late, 10 runs each).
for k in $(echo $ARMS | tr ' ' '\n' | grep '^c' | grep -o 'k[0-9]*' | sort -u | tr -d k); do
  for r in $(seq 10); do
    env -u TE_STAMP TE_KCAL=1 TE_K=$k TE_POSTMS=1000 build/inst/bin/v3compat-run -- build/test/group_end 128 300 post abrt vfork 2>&1 >/dev/null | grep '^@@K'
  done | awk '{print $2/1e6}' | sort -g | awk -v k=$k '{x[NR]=$1} END {printf "RESULT calibration K=%d: main ms over %d runs: median %.2f max %.2f\n", k, NR, x[int((NR+1)/2)], x[NR]}'
done
for i in $(seq "$N"); do
  for a in $ARMS; do
    # ARM: b base, c this branch, o this branch with $OPTS, n native; then TE_POSTMS, q (no stamps), xCAP threads.
    cap=64; spec=${a#?}; case $spec in *x*) cap=${spec#*x}; spec=${spec%x*} ;; esac
    k=0; case $spec in *k*) k=${spec#*k}; spec=${spec%k*} ;; esac
    pm=$spec; cw=; case $pm in *w) pm=${pm%w}; cw="TE_CSW=1" ;; esac
    st=1; case $pm in *q) pm=${pm%q}; st= ;; esac
    opts=
    case $a in
      c*) pre=build/inst/bin/v3compat-run; T=build/test/group_end ;;
      o*) pre=build/inst/bin/v3compat-run; T=build/test/group_end; opts=$OPTS ;;
      b*) pre=/tmp/base/build/inst/bin/v3compat-run; T=/tmp/base/build/test/group_end ;;
      n*) pre=env; T=build/test/group_end ;;
    esac
    # An empty TE_STAMP still counts as set: unset it for q arms.
    stv=TE_STAMP=1; [ -z "$st" ] && stv="-u TE_STAMP"
    env $stv $cw TE_K=$k V3COMPAT_DR_OPTS=$opts TE_POSTMS=$pm $pre -- "$T" $cap 300 post abrt vfork >/dev/null 2>lab-out/e.txt &
    p=$!; t=0
    while kill -0 $p 2>/dev/null && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
    hang=0; kill -0 $p 2>/dev/null && { hang=1; kill -9 $p; }
    wait $p; rc=$?
    w=0; while pgrep -x group_end >/dev/null && [ $w -lt 20 ]; do sleep 0.1; w=$((w + 1)); done
    out=0; pgrep -x group_end >/dev/null && { out=1; pkill -9 -x group_end; }
    [ $rc != 3 ] && cp lab-out/e.txt lab-out/err-$a-$i.txt
    grep '^@@H' lab-out/e.txt | sed "s/^/$a /" >> lab-out/holds.txt
    echo "@@R $a $i $p $rc $hang $out $(grep '^@@T' lab-out/e.txt | awk '{print $2 "=" $3}' | tr '\n' ' ')$(grep -m1 '^@@C' lab-out/e.txt)" >> lab-out/runs.txt
  done
  [ "$i" = 20 ] && echo "RESULT after 20 iterations: $(grep -c '@@C' lab-out/runs.txt) runs with an @@C line"
done
# Hold times (diag-holdtime builds): b arms with the base's symbols, the others with this branch's.
if [ -f lab-out/holds.txt ]; then
  BDBG=$HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' /tmp/base/cmake/FetchDynamoRIO.cmake 2>/dev/null)/lib64/release/libdynamorio.so.debug
  { printf '#include <stdio.h>\n#include <time.h>\n#include <x86intrin.h>\nint main(void){struct timespec a,b,d={0,200000000};unsigned long long t0,t1;clock_gettime(CLOCK_MONOTONIC,&a);t0=__rdtsc();nanosleep(&d,0);t1=__rdtsc();clock_gettime(CLOCK_MONOTONIC,&b);printf("%%.4f\\n",(t1-t0)/((b.tv_sec-a.tv_sec)*1e9+(b.tv_nsec-a.tv_nsec)));return 0;}\n' > /tmp/tsc.c && gcc -O2 /tmp/tsc.c -o /tmp/tsc && python3 lab/holds.py lab-out/holds.txt "$DBG" "$(/tmp/tsc)" "$(echo $ARMS | tr " " "\\n" | grep -v "^b" | tr "\\n" " ")" | tee lab-out/holds-summary.txt | grep '^RESULT'; }
  python3 lab/holds.py lab-out/holds.txt "$BDBG" "$(/tmp/tsc)" "$(echo $ARMS | tr " " "\\n" | grep "^b" | tr "\\n" " ")" | tee -a lab-out/holds-summary.txt | grep '^RESULT'
fi
if [ -n "$NOTRACE" ]; then
  for a in $ARMS; do
    awk -v a=$a '$2 == a {n++; if ($5 != 3) {b++; r[$5]++}; h += $6; o += $7} END {s = ""; for (k in r) s = s " " k ":" r[k];
      printf "RESULT %s: %d runs, status != 3 in %d (%s ), hangs %d, children outliving %d\n", a, n, b, s, h, o}' lab-out/runs.txt
  done
  grep -E '^@@R \S+ \S+ \S+ [0-9]+' lab-out/runs.txt | awk '$5 != 3' | sed 's/^/RESULT   /' | head -80
  exit 0
fi
sleep 2; sudo pkill -INT -x bpftrace; wait
grep -i lost lab-out/bt.err | sed 's/^/RESULT bpftrace: /' | head -3
python3 lab/exitstall.py lab-out/runs.txt lab-out/bt.txt "$DBG" | tee lab-out/summary.txt | grep '^RESULT'
exit 0
