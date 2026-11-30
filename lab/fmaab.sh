#!/bin/bash
# fmaab.sh REPS: base (/tmp/base, origin/main) against this build, interleaved per rep on this runner: the scalar FMA
# micro rows (and the vpsllvq helper row as control), Java Bench's rounds and wall time with its checksum against
# native, duckdb compute (no change expected), javac's class files by hash.
set -u
cd "$(dirname "$0")/.." || exit 1
REPS=${1:-4}
B=/tmp/bench
declare -A RUN=([base]=/tmp/base/build/inst/bin/v3compat-run [new]=$PWD/build/inst/bin/v3compat-run)
grep -m1 'model name' /proc/cpuinfo; nproc
export PATH="${JAVA_HOME_21_X64:-/usr/lib/jvm/default}/bin:$PATH"
one() { # rep cfg workload cmd...
  local r=$1 c=$2 w=$3; shift 3
  local t0=$EPOCHREALTIME
  timeout -k 10 900 "$@" >/tmp/p-out 2>/tmp/p-err; local rc=$?
  local wall=$(python3 -c "print('%.3f' % ($EPOCHREALTIME - $t0))")
  echo "RESULT $w $c rep=$r rc=$rc wall=$wall $(grep -E '^checksum' /tmp/p-out | head -1) out=$(grep -vE '^(round|total|micro|kernel) ' /tmp/p-out | sed -E 's/[0-9]+\.[0-9]+ (s|ms)//g' | sha256sum | cut -c1-10)"
  grep -E '^(round|total|micro|kernel) ' /tmp/p-out | sed "s/^/DETAIL $w $c rep=$r /"
  [ $rc != 0 ] && { echo "STDERR-HEAD $w $c rep=$r"; head -c 600 /tmp/p-err | head -8; }
}
javac_hash() { find /tmp/jo -name '*.class' | sort | xargs sha256sum | sed 's/ .*\//  /' | sha256sum | cut -c1-12; }
one 0 native bench java -XX:UseAVX=2 -cp $B/classes Bench 8 1
one 0 native duckdb-compute ./duckdb -csv -noheader -c 'select sum(range*range) from range(30000000)'
rm -rf /tmp/jo; mkdir -p /tmp/jo; javac -J-XX:UseAVX=2 -d /tmp/jo bench/Bench.java; echo "RESULT javac native classes=$(javac_hash)"
for r in $(seq $REPS); do
  for c in base new; do
    one $r $c fma-micro ${RUN[$c]} -- $B/fma 1 micro
    one $r $c bench ${RUN[$c]} -- java -XX:UseAVX=2 -cp $B/classes Bench 8 1
    one $r $c duckdb-compute ${RUN[$c]} -- ./duckdb -csv -noheader -c 'select sum(range*range) from range(30000000)'
    rm -rf /tmp/jo; mkdir -p /tmp/jo
    ${RUN[$c]} -- javac -J-XX:UseAVX=2 -d /tmp/jo bench/Bench.java >/dev/null 2>&1; echo "RESULT javac $c rep=$r rc=$? classes=$(javac_hash)"
  done
done
