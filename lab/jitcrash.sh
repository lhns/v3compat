#!/bin/bash
# jitcrash.sh N: crash and wrong-output rates of -ro2sandbox_threshold 0 against the shipped options, interleaved.
# Bench's checksum and javac's class files are compared with native; any rc != 0 or a different digest is bad.
set -u
grep -m1 'model name' /proc/cpuinfo
RUN=$PWD/build/inst/bin/v3compat-run
B=/tmp/bench
dig() { sha256sum | cut -c1-12; }
nb=$(java -XX:UseAVX=2 -cp $B/classes Bench 4 1 | grep checksum | dig)
rm -rf /tmp/jn && mkdir -p /tmp/jn && javac -J-XX:UseAVX=2 -d /tmp/jn bench/Bench.java && nj=$(cat /tmp/jn/*.class | dig)
declare -A bad runs
for i in $(seq ${1:-100}); do for c in base r2s0; do
  o=""; [ $c = r2s0 ] && o="-ro2sandbox_threshold 0"
  V3COMPAT_DR_OPTS="$o" timeout 600 $RUN -- java -XX:UseAVX=2 -cp $B/classes Bench 4 1 >/tmp/o 2>/tmp/e; rc=$?
  d=$(grep checksum /tmp/o | dig); runs[b$c]=$((${runs[b$c]:-0}+1))
  if [ $rc != 0 ] || [ "$d" != "$nb" ]; then bad[b$c]=$((${bad[b$c]:-0}+1)); echo "RESULT bad bench $c i=$i rc=$rc"; mkdir -p lab-out/bad; cp /tmp/e lab-out/bad/bench-$c-$i.err; fi
  if [ $((i % 4)) = 0 ]; then
    rm -rf /tmp/jo && mkdir -p /tmp/jo
    V3COMPAT_DR_OPTS="$o" timeout 900 $RUN -- javac -J-XX:UseAVX=2 -d /tmp/jo bench/Bench.java >/dev/null 2>/tmp/e; rc=$?
    d=$(cat /tmp/jo/*.class 2>/dev/null | dig); runs[j$c]=$((${runs[j$c]:-0}+1))
    if [ $rc != 0 ] || [ "$d" != "$nj" ]; then bad[j$c]=$((${bad[j$c]:-0}+1)); echo "RESULT bad javac $c i=$i rc=$rc"; mkdir -p lab-out/bad; cp /tmp/e lab-out/bad/javac-$c-$i.err; fi
  fi
done; done
for k in bbase br2s0 jbase jr2s0; do echo "RESULT $k bad ${bad[$k]:-0} of ${runs[$k]:-0}"; done
