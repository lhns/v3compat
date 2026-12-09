#!/bin/bash
# exitstall.sh N [ARMS]: vfork-group-end's `post abrt` (test/group_end.c, 64 threads churning, a vfork child, abort()
# TE_POSTMS after main's go) N times per arm, interleaved, with lab/exitstall.bt tracing main from its last stdout
# write to its exit_group. Arms: c20 the client (the ctest case), c1000 the client with the abort 1 s late (main's
# delay uncensored), n20 native; b20/b1000 the client built from origin/main in /tmp/base (ab parts).
# lab/exitstall.py turns the trace into RESULT lines.
grep -m1 "model name" /proc/cpuinfo; uname -r; nproc
ulimit -c 0
sudo apt-get install -y -qq bpftrace >/dev/null 2>&1; bpftrace --version
N=$1; ARMS=${2:-c20 n20}
DRC=$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' cmake/FetchDynamoRIO.cmake)
DBG=$HOME/.cache/v3compat/dr-$DRC/lib64/release/libdynamorio.so.debug
echo "DynamoRIO $DRC"; ls -l "$DBG"
mkdir -p lab-out
sudo BPFTRACE_MAP_KEYS_MAX=65536 bpftrace lab/exitstall.bt > lab-out/bt.txt 2> lab-out/bt.err &
for w in $(seq 120); do grep -q '@@B ready' lab-out/bt.txt 2>/dev/null && break; sleep 1; done
grep -q '@@B ready' lab-out/bt.txt || { echo "RESULT bpftrace did not start"; cat lab-out/bt.err; exit 1; }
: > lab-out/runs.txt
for i in $(seq "$N"); do
  for a in $ARMS; do
    case $a in
      c*) pre=build/inst/bin/v3compat-run; T=build/test/group_end ;;
      b*) pre=/tmp/base/build/inst/bin/v3compat-run; T=/tmp/base/build/test/group_end ;;
      n*) pre=env; T=build/test/group_end ;;
    esac
    TE_STAMP=1 TE_POSTMS=${a#?} $pre -- "$T" 64 300 post abrt vfork >/dev/null 2>lab-out/e.txt &
    p=$!; t=0
    while kill -0 $p 2>/dev/null && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
    hang=0; kill -0 $p 2>/dev/null && { hang=1; kill -9 $p; }
    wait $p; rc=$?
    w=0; while pgrep -x group_end >/dev/null && [ $w -lt 20 ]; do sleep 0.1; w=$((w + 1)); done
    out=0; pgrep -x group_end >/dev/null && { out=1; pkill -9 -x group_end; }
    echo "@@R $a $i $p $rc $hang $out $(grep '^@@T' lab-out/e.txt | awk '{print $2 "=" $3}' | tr '\n' ' ')" >> lab-out/runs.txt
  done
done
sleep 2; sudo pkill -INT -x bpftrace; wait
grep -i lost lab-out/bt.err | sed 's/^/RESULT bpftrace: /' | head -3
python3 lab/exitstall.py lab-out/runs.txt lab-out/bt.txt "$DBG" | tee lab-out/summary.txt | grep '^RESULT'
exit 0
