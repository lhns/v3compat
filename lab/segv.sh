#!/bin/bash
# segv.sh MODE RUNS: regstress 8 3 fmajit sig failing under DynamoRIO alone and the empty client. Builds the fork at
# $FORK (release and debug) and runs it there, keeping each failure's stderr. MODE dbg: debug build, DR alone and the
# empty client; rel: release with -stderr_mask 15 (internal errors printed).
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
FORK=${FORK:-fcf363f87f2c80d64f4f7218106731c0be62c590}
mkdir -p lab-out/keep
b() { # b NAME CMAKEFLAGS
  [ -x /tmp/dr-$1/bin64/drrun ] && return 0
  rm -rf /tmp/src-$1; git clone -q https://github.com/lhns/dynamorio /tmp/src-$1 && git -C /tmp/src-$1 checkout -q $FORK || return 1
  cmake -S /tmp/src-$1 -B /tmp/b-$1 -DCMAKE_ASM_COMPILER=as -DCMAKE_INSTALL_PREFIX=/tmp/dr-$1 -DBUILD_DOCS=OFF -DBUILD_TESTS=OFF \
    -DBUILD_SAMPLES=OFF -DBUILD_CLIENTS=OFF -DBUILD_EXT=OFF $2 >/dev/null && cmake --build /tmp/b-$1 --target install -j$(nproc) >/dev/null
}
run() { # run NAME RUNS TIMEOUT cmd...
  n=$1; N=$2; T=$3; shift 3; bad=0; codes=""
  for i in $(seq $N); do
    timeout -s KILL $T "$@" >/tmp/s.out 2>/tmp/s.err; rc=$?
    if [ $rc != 0 ]; then bad=$((bad+1)); codes="$codes $rc"; cp /tmp/s.err lab-out/keep/$n.$i.err
      [ $bad -le 3 ] && { echo "--- $n run $i rc=$rc"; grep -v "^WARNING: cannot find\|does not appear" /tmp/s.err | head -20; }; fi
  done
  echo "RESULT segv $n: $bad of $N bad (codes:$codes)"
}
RS=build/test/regstress
case $1 in
dbg) b dbg "-DDEBUG=ON -DINTERNAL=ON" || { echo "RESULT build failed"; exit 1; }
     cmake -S lab/nullclient -B /tmp/null-dbg -DDynamoRIO_DIR=/tmp/dr-dbg/cmake >/dev/null && cmake --build /tmp/null-dbg >/dev/null
     run dbg-dr $2 300 /tmp/dr-dbg/bin64/drrun -debug -no_enable_reset -no_ignore_syscalls -- $RS 8 3 fmajit sig
     run dbg-null $2 300 /tmp/dr-dbg/bin64/drrun -debug -no_enable_reset -no_ignore_syscalls -c /tmp/null-dbg/libnull.so -- $RS 8 3 fmajit sig ;;
rel) b rel "-DDEBUG=OFF" || { echo "RESULT build failed"; exit 1; }
     run rel-dr $2 60 /tmp/dr-rel/bin64/drrun -no_enable_reset -no_ignore_syscalls -stderr_mask 15 -- $RS 8 3 fmajit sig ;;
esac
