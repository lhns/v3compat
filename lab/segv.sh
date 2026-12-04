#!/bin/bash
# segv.sh MODE RUNS: regstress 8 3 fmajit sig failing under DynamoRIO alone and the empty client. Builds the fork at
# $FORK (release and debug) and runs it there, keeping each failure's stderr. MODE dbg: debug build, DR alone and the
# empty client; rel: release with -stderr_mask 15 (internal errors printed).
cd "$(dirname "$0")/.." || { echo "RESULT broken: no repo root"; exit 1; }
grep -m1 "model name" /proc/cpuinfo
FORK=${FORK:-e6c45a8db01ddd5bfd8e16b2bc6fea913498e971}  # lab-vmpoison on the fork: b4264d09 + -lab_poison 1|2
mkdir -p lab-out/keep
b() { # b NAME CMAKEFLAGS. A failure prints a RESULT line: lab.yml pipes through grep, so an exit code alone shows green.
  [ -x /tmp/dr-$1/bin64/drrun ] && return 0
  { rm -rf /tmp/src-$1; git clone -q https://github.com/lhns/dynamorio /tmp/src-$1 && git -C /tmp/src-$1 checkout -q $FORK &&
    git -C /tmp/src-$1 submodule update -q --init --depth 1 third_party/elfutils &&
    cmake -S /tmp/src-$1 -B /tmp/b-$1 -DCMAKE_ASM_COMPILER=as -DCMAKE_INSTALL_PREFIX=/tmp/dr-$1 -DBUILD_DOCS=OFF -DBUILD_TESTS=OFF       -DBUILD_SAMPLES=OFF -DBUILD_CLIENTS=OFF $2 && cmake --build /tmp/b-$1 --target install -j$(nproc); } >/tmp/b-$1.log 2>&1 &&
    [ -x /tmp/dr-$1/bin64/drrun ] && return 0
  grep -m5 -B2 -A5 -E 'error:|make.*Error' /tmp/b-$1.log; echo "RESULT broken: DynamoRIO $1 build of $FORK failed"; return 1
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
# Cores of failed runs go to /tmp/cores; gdbdr prints every thread's backtrace and the registers, with DynamoRIO's
# symbols loaded at its mapped base (link base 0x71000000), from a core or a live (hung) process.
cores_on() { command -v gdb >/dev/null || sudo apt-get install -y -qq gdb >/dev/null 2>&1; ulimit -c unlimited; sudo mkdir -p /tmp/cores && sudo chmod 1777 /tmp/cores &&
  sudo sysctl -q -w kernel.core_pattern=/tmp/cores/core.%p && rm -f /tmp/cores/core.*; }
gdbdr() { # gdbdr DEBUGFILE TARGET...: TARGET is "EXE CORE" or "-p PID"
  local D=$1 base off; shift
  base=$(sudo timeout -k 10 120 gdb -batch -ex "info proc mappings" "$@" 2>/dev/null | awk '$1 ~ /^0x/ && /libdynamorio/ {print $1; exit}')
  [ -n "$base" ] && off=$(printf '%#x' $((base - 0x71000000))) && echo "  # libdynamorio at $base"
  sudo timeout -k 10 120 gdb -batch ${off:+-ex "add-symbol-file $D -o $off"} -ex "info threads" -ex "thread apply all bt 30"     -ex "info registers" "$@" 2>&1 | grep -E '^(Thread|#|\*|  [0-9]|r[a-z0-9]+ +0x|eflags)' | sed -E 's/ at \/tmp\/src-[a-z0-9]+\// at /'
}
crashbt() { # crashbt DEBUGFILE PID: a DynamoRIO crash paused by -pause_on_error: the crashing thread unwound from the
  # report's registers.
  local D=$1 ap=$2 base pc tid sp bp off
  base=$(grep -oE 'Base: 0x[0-9a-f]+' /tmp/s.err | head -1 | cut -d' ' -f2); pc=$(grep -oE 'at pc 0x[0-9a-f]+' /tmp/s.err | head -1 | cut -d' ' -f3)
  tid=$(grep -oE 'in thread [0-9]+' /tmp/s.err | head -1 | cut -d' ' -f3)
  sp=$(grep -oE 'esp=0x[0-9a-f]+' /tmp/s.err | head -1 | cut -d= -f2); bp=$(grep -oE 'ebp=0x[0-9a-f]+' /tmp/s.err | head -1 | cut -d= -f2)
  [ -n "$base" ] && [ -n "$tid" ] && [ -n "$sp" ] || return 0
  off=$(printf '%#x' $((base - 0x71000000))); echo "CRASHING THREAD $tid pc $pc"
  sudo timeout -k 10 120 gdb -p $ap -batch -ex "add-symbol-file $D -o $off" -ex "python
import gdb
for t in gdb.selected_inferior().threads():
    if t.ptid[1] == $tid: t.switch()
" -ex "set \$rip=$pc" -ex "set \$rsp=$sp" -ex "set \$rbp=$bp" -ex "bt 30" 2>&1 | grep -E '^#' | sed -E 's/ at \/tmp\/src-[a-z0-9]+\// at /'
}
runone() { # runone T CMD...: run CMD, stderr to /tmp/s.err; past T seconds a hang: backtraces of the live process, then
  # SIGKILL (status 137); the backtraces are in /tmp/hang.bt.
  local T=$1 p t=0; shift; rm -f /tmp/hang.bt
  "$@" >/dev/null 2>/tmp/s.err & p=$!
  while kill -0 $p 2>/dev/null && [ $t -lt $((T * 2)) ]; do grep -q "Received SIG" /tmp/s.err && { sleep 1; break; }; sleep 0.5; t=$((t + 1)); done
  if kill -0 $p 2>/dev/null; then
    local ap=$(pgrep -n -f "${HANGPAT:-regstress 8 3}"); [ -n "$ap" ] && { gdbdr "$GDBD" -p $ap; crashbt "$GDBD" $ap; } > /tmp/hang.bt
    pkill -9 -f "${HANGPAT:-regstress 8 3}"; kill -9 $p 2>/dev/null; wait $p 2>/dev/null; return 137
  fi
  wait $p
}
fail() { # fail ARM RUN RC: one line naming the arm, exit code and kind, then the report's lines (symbolized) and
  # the stderr's tail; the whole stderr is kept in lab-out/keep.
  local a=$1 i=$2 rc=$3 kind=other D=/tmp/dr-$1/lib64/release/libdynamorio.so.debug; [ -f $D ] || D=/tmp/dr-$1/lib64/debug/libdynamorio.so.debug
  grep -q "internal crash" /tmp/s.err && kind=dr-crash || { [ $rc = 137 ] && kind=kill; [ $rc = 139 ] && kind=sigsegv; }
  echo "FAIL $a run $i rc=$rc kind=$kind"; cp /tmp/s.err lab-out/keep/$a.$i.err
  grep -v "^WARNING: cannot find\|does not appear" /tmp/s.err | grep -E "internal crash|Received SIG|Base:|pc 0x|esp=|VMP|POISON|ASSERT|rank" | head -24 | sed 's/^/  | /'
  base=$(grep -oE 'Base: 0x[0-9a-f]+' /tmp/s.err | head -1 | cut -d' ' -f2); pc=$(grep -ioE 'at PC 0x[0-9a-f]+' /tmp/s.err | head -1 | cut -d' ' -f3)
  [ -n "$base" ] && [ -n "$pc" ] && [ -f $D ] && { o=$(printf '%#x' $((pc - base + 0x71000000))); echo "  | sym $o: $(addr2line -f -i -e $D $o | tr '
' ' ')"; }
  tail -4 /tmp/s.err | sed 's/^/  ~ /'
  local c=$(ls -t /tmp/cores/core.* 2>/dev/null | head -1)
  if [ -n "$c" ]; then echo "  # core $c"; gdbdr $D $RS $c > lab-out/keep/$a.$i.bt; head -400 lab-out/keep/$a.$i.bt | sed 's/^/  @ /'
  elif [ -s /tmp/hang.bt ]; then echo "  # hang, live process"; cp /tmp/hang.bt lab-out/keep/$a.$i.bt; head -400 /tmp/hang.bt | sed 's/^/  @ /'; fi
  sudo rm -f /tmp/cores/core.* /tmp/hang.bt
}
RS=build/test/regstress
case $1 in
dbg) b dbg "-DDEBUG=ON -DINTERNAL=ON" || exit 1
     cmake -S lab/nullclient -B /tmp/null-dbg -DDynamoRIO_DIR=/tmp/dr-dbg/cmake >/dev/null && cmake --build /tmp/null-dbg >/dev/null ||
       { echo "RESULT broken: null client build failed"; exit 1; }
     run dbg-dr $2 300 /tmp/dr-dbg/bin64/drrun -debug -no_enable_reset -no_ignore_syscalls -- $RS 8 3 fmajit sig
     run dbg-null $2 300 /tmp/dr-dbg/bin64/drrun -debug -no_enable_reset -no_ignore_syscalls -c /tmp/null-dbg/libnull.so -- $RS 8 3 fmajit sig ;;
rel) b rel "-DDEBUG=OFF" || exit 1
     run rel-dr $2 60 /tmp/dr-rel/bin64/drrun -no_enable_reset -no_ignore_syscalls -stderr_mask 15 -- $RS 8 3 fmajit sig ;;
esac
# sym: symbolize the crash PCs seen (link addresses); bt: rerun until a crash pauses, then gdb backtraces of the
# crashing thread (registers from the report) and of every thread.
case $1 in
sym) b rel "-DDEBUG=OFF" || exit 1; D=/tmp/dr-rel/lib64/release/libdynamorio.so.debug
     for a in 0x7109610c 0x71082ff2; do echo "SYM $a:"; addr2line -f -i -e $D $a; done
     gdb -batch -ex "disassemble 0x71096060,0x71096130" $D 2>/dev/null | tail -40
     gdb -batch -ex "disassemble 0x71082fa0,0x71083000" $D 2>/dev/null | tail -30 ;;
bt) b rel "-DDEBUG=OFF" || exit 1; D=/tmp/dr-rel/lib64/release/libdynamorio.so.debug; got=0
    for i in $(seq ${2:-200}); do
      /tmp/dr-rel/bin64/drrun -no_enable_reset -no_ignore_syscalls -stderr_mask 15 -pause_on_error ${3:+-lab_poison $3} -- $RS 8 3 fmajit sig >/tmp/b.out 2>/tmp/b.err &
      p=$!; t=0
      while kill -0 $p 2>/dev/null && [ $t -lt 300 ]; do grep -qE "Received SIG|POISON" /tmp/b.err && break; sleep 0.2; t=$((t+1)); done
      if grep -q "Received SIG" /tmp/b.err; then
        sleep 1; got=$((got+1)); echo "=== crash $got (run $i)"; grep -v "^WARNING: cannot\|does not appear" /tmp/b.err | head -12
        pid=$(pgrep -n regstress); base=$(grep -oE 'Base: 0x[0-9a-f]+' /tmp/b.err | head -1 | cut -d' ' -f2)
        pc=$(grep -oE 'at pc 0x[0-9a-f]+' /tmp/b.err | head -1 | cut -d' ' -f3); tid=$(grep -oE 'in thread [0-9]+' /tmp/b.err | head -1 | cut -d' ' -f3)
        sp=$(grep -oE 'esp=0x[0-9a-f]+' /tmp/b.err | head -1 | cut -d= -f2); bp=$(grep -oE 'ebp=0x[0-9a-f]+' /tmp/b.err | head -1 | cut -d= -f2)
        off=$(printf '%#x' $((base - 0x71000000)))
        echo "pc offset $(printf '%#x' $((pc - base + 0x71000000)))"
        n=$(sudo gdb -p $pid -batch -ex "info threads" 2>/dev/null | grep -n "LWP $tid" | head -1 | grep -oE '^\s*[0-9]+:\s*\*?\s*[0-9]+' | grep -oE '[0-9]+$')
        sudo gdb -p $pid -batch -ex "add-symbol-file $D -o $off" -ex "thread find $tid" \
          -ex "info threads" -ex "thread apply all bt 25" 2>&1 | grep -E '^(Thread|#|\*|  [0-9])' | sed -E 's/ at \/tmp\/src-rel\// at /' | head -300
        # the crashing thread, unwound from the fault: rip/rsp/rbp from the report
        sudo gdb -p $pid -batch -ex "add-symbol-file $D -o $off" -ex "info threads" -ex "python
import gdb
for t in gdb.selected_inferior().threads():
    if t.ptid[1] == $tid: t.switch()
" -ex "set \$rip=$pc" -ex "set \$rsp=$sp" -ex "set \$rbp=$bp" -ex "bt 30" -ex "info registers" 2>&1 | grep -E '^#|^r[a-z0-9]+ ' | sed -E 's/ at \/tmp\/src-rel\// at /'
        kill -9 $p; wait $p 2>/dev/null
        [ $got -ge 3 ] && break
      else wait $p 2>/dev/null; fi
    done
    echo "RESULT segv bt: $got crashes caught" ;;
client) # the client at high counts, messages on: immune or lucky? Built against the fork at $FORK ($FORK defaults to the
     # poison fork; FORK=<pin> runs the client without the lab patch). $4: extra DR options, e.g. -enable_traces.
     b rel "-DDEBUG=OFF" || exit 1
     { cmake -S . -B /tmp/bfx -DV3COMPAT_DR_ROOT=/tmp/dr-rel && cmake --build /tmp/bfx -j; } >/tmp/bfx.log 2>&1 && [ -x /tmp/bfx/inst/bin/v3compat-run ] ||
       { grep -m5 -B2 -A5 -E 'error:|make.*Error' /tmp/bfx.log; echo "RESULT broken: client build against $FORK failed"; exit 1; }
     V3COMPAT_DR_OPTS="-stderr_mask 15 $4" run client-$3 $2 120 /tmp/bfx/inst/bin/v3compat-run -- /tmp/bfx/test/regstress 8 3 fmajit sig ;;
vmp) # vmp RUNS ARM: DynamoRIO alone, traces on, -lab_poison ARM (1 multi entries, 2 fixed heap blocks): every
    # failure's poison report and crash line.
    b rel "-DDEBUG=OFF" || exit 1; cores_on; bad=0; hits=0; stale=0
    for i in $(seq $2); do
      GDBD=/tmp/dr-rel/lib64/release/libdynamorio.so.debug runone 60 /tmp/dr-rel/bin64/drrun -no_enable_reset -no_ignore_syscalls -stderr_mask 15 -pause_on_error -lab_poison $3 -- $RS 8 3 fmajit sig; rc=$?
      if grep -q VMPSTALE /tmp/s.err; then stale=$((stale+1)); [ $stale -le 25 ] && { echo "STALE run $i rc=$rc"; grep -E "VMPSTALE|VMPSYNCH|VMPMD" /tmp/s.err | head -14 | sed 's/^/  s /'; }; fi
      [ $rc = 0 ] && continue; bad=$((bad+1)); grep -qE "VMPOISON|HPOISON|VMPTLIST" /tmp/s.err && hits=$((hits+1))
      fail rel $i $rc
    done
    echo "RESULT segv vmp arm $3: $bad of $2 bad, $hits with a poison report, $stale with a case-9381 fallback" ;;
smoke) # smoke SHA: the failure harness itself: an app SIGSEGV under DynamoRIO (a core) and a hang (live backtraces).
     FORK=$2 b arm0 "-DDEBUG=OFF" || exit 1; cores_on; RS=/bin/sleep
     GDBD=/tmp/dr-arm0/lib64/release/libdynamorio.so.debug runone 60 /tmp/dr-arm0/bin64/drrun -stderr_mask 15 -- /bin/sh -c 'kill -SEGV $$'; rc=$?
     RS=/bin/sh; fail arm0 1 $rc
     cat > /tmp/hang.c <<'HC'
#include <unistd.h>
int main(void) { for (;;) pause(); }
HC
     gcc -o /tmp/regstress-hang /tmp/hang.c; ln -sf /tmp/regstress-hang "/tmp/regstress 8 3"
     GDBD=/tmp/dr-arm0/lib64/release/libdynamorio.so.debug runone 5 /tmp/dr-arm0/bin64/drrun -stderr_mask 15 -- "/tmp/regstress 8 3"; rc=$?
     RS="/tmp/regstress 8 3"; fail arm0 2 $rc
     echo "RESULT smoke done" ;;
arms) # arms RUNS SHA...: DynamoRIO alone, traces on, each fork commit built and run in turn per round, so
     # every arm sees the same CPU: crash counts for a base and candidate fixes.
     n=$2; shift 2; k=0; names=""
     for s in "$@"; do FORK=$s b arm$k "-DDEBUG=OFF" || exit 1; names="$names arm$k"; k=$((k+1)); done
     cores_on; declare -A bad
     for i in $(seq $n); do
       for a in $names; do
         GDBD=/tmp/dr-$a/lib64/release/libdynamorio.so.debug runone 60 /tmp/dr-$a/bin64/drrun -no_enable_reset -no_ignore_syscalls -stderr_mask 15 -pause_on_error -- build/test/${PROG:-regstress 8 3 fmajit sig}; rc=$?
         [ $rc = 0 ] || { bad[$a]=$((${bad[$a]:-0}+1)); fail $a $i $rc; }
       done
     done
     k=0; for s in "$@"; do echo "RESULT segv arm$k ${s:0:8}: ${bad[arm$k]:-0} of $n bad"; k=$((k+1)); done ;;
darms) # darms RUNS SHA...: as arms on debug builds (-loglevel 1): each run's count of late-trace squashes
     # (num_flush_late_trace_squash, from the global log's stats) and any assert, e.g. a lock rank violation.
     n=$2; shift 2; k=0; names=""
     for s in "$@"; do FORK=$s b darm$k "-DDEBUG=ON -DINTERNAL=ON" || exit 1; names="$names darm$k"; k=$((k+1)); done
     cores_on; declare -A bad sq sqruns
     for i in $(seq $n); do
       for a in $names; do
         rm -rf /tmp/lg; mkdir -p /tmp/lg
         GDBD=/tmp/dr-$a/lib64/debug/libdynamorio.so.debug runone 300 /tmp/dr-$a/bin64/drrun -debug -loglevel ${DLOG:-1} -logdir /tmp/lg -no_enable_reset -no_ignore_syscalls -stderr_mask 15 -- build/test/${PROG:-regstress 8 3 fmajit sig}; rc=$?
         c=$(grep -rhoa "grown-in trace *: *[0-9]*" /tmp/lg 2>/dev/null | grep -o "[0-9]*$" | awk '{t+=$1} END {print t+0}')
         c=$((c + $(grep -c LATESQUASH /tmp/s.err)))
         sq[$a]=$((${sq[$a]:-0}+c)); [ "$c" -gt 0 ] && sqruns[$a]=$((${sqruns[$a]:-0}+1))
         [ $rc = 0 ] || { bad[$a]=$((${bad[$a]:-0}+1)); fail $a $i $rc; }
       done
     done
     k=0; for s in "$@"; do a=darm$k; echo "RESULT segv debug $a ${s:0:8}: ${bad[$a]:-0} of $n bad; late squashes ${sq[$a]:-0} in ${sqruns[$a]:-0} runs"; k=$((k+1)); done
     ls /tmp/lg/*/ 2>/dev/null | head -5; grep -rha "Flush walks\|flushes" /tmp/lg 2>/dev/null | head -6 ;;
carms) # carms RUNS SHA...: as arms, but the client built against each arm, traces on (-enable_traces),
     # 120 s per run (137: a hang killed).
     n=$2; shift 2; k=0; names=""
     for s in "$@"; do
       FORK=$s b arm$k "-DDEBUG=OFF" || exit 1
       { cmake -S . -B /tmp/bfx-arm$k -DV3COMPAT_DR_ROOT=/tmp/dr-arm$k && cmake --build /tmp/bfx-arm$k -j; } >/tmp/bfx.log 2>&1 &&
         [ -x /tmp/bfx-arm$k/inst/bin/v3compat-run ] ||
         { grep -m5 -B2 -A5 -E 'error:|make.*Error' /tmp/bfx.log; echo "RESULT broken: client build against $s failed"; exit 1; }
       names="$names arm$k"; k=$((k+1))
     done
     cores_on; declare -A bad codes
     for i in $(seq $n); do
       for a in $names; do
         V3COMPAT_DR_OPTS="-stderr_mask 15 -enable_traces -pause_on_error" GDBD=/tmp/dr-$a/lib64/release/libdynamorio.so.debug runone 120 /tmp/bfx-$a/inst/bin/v3compat-run -- /tmp/bfx-$a/test/${PROG:-regstress 8 3 fmajit sig}; rc=$?
         [ $rc = 0 ] || { bad[$a]=$((${bad[$a]:-0}+1)); codes[$a]="${codes[$a]} $rc"; fail $a $i $rc; }
       done
     done
     k=0; for s in "$@"; do echo "RESULT segv client arm$k ${s:0:8}: ${bad[arm$k]:-0} of $n bad (codes:${codes[arm$k]})"; k=$((k+1)); done ;;
tr) # DynamoRIO alone, traces on (default) and off, interleaved.
    b rel "-DDEBUG=OFF" || exit 1; on=0; off=0
    for i in $(seq $2); do
      timeout -s KILL 60 /tmp/dr-rel/bin64/drrun -no_enable_reset -no_ignore_syscalls -stderr_mask 15 -- $RS 8 3 fmajit sig >/dev/null 2>/tmp/s.err || { on=$((on+1)); grep -m1 "internal crash" /tmp/s.err; }
      timeout -s KILL 60 /tmp/dr-rel/bin64/drrun -no_enable_reset -no_ignore_syscalls -stderr_mask 15 -disable_traces -- $RS 8 3 fmajit sig >/dev/null 2>/tmp/s.err || { off=$((off+1)); grep -m1 "internal crash" /tmp/s.err; }
    done
    echo "RESULT segv traces-on: $on of $2 bad"; echo "RESULT segv traces-off: $off of $2 bad" ;;
esac
