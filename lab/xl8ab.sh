#!/bin/bash
# xl8ab.sh N ARM=COMMIT...: faults taken during the exit's synch. test/exit_faulting.c: 8 threads take SIGILL (or
# SIGFPE) over and over, each skipped by the app's handler, while main _exits with 3 after MS ms (1, 20, 200).
# DynamoRIO alone and the empty client built on each fork COMMIT, and native, interleaved. A run alive after 50 s is
# a hang: kernel stacks and gdb's backtraces (DynamoRIO's symbols) are kept, then it is killed. Every run must exit 3.
grep -m1 "model name" /proc/cpuinfo; uname -r; nproc
N=${1:-100}; shift
sudo sysctl -q kernel.yama.ptrace_scope=0
declare -A RUN=([native]=""); declare -A DBG; ARMS="native"
for e in "$@"; do
  n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/$n -B /tmp/$n/build >/dev/null && cmake --build /tmp/$n/build -j >/dev/null || { echo "arm $n failed to build"; exit 1; }
  DR=$HOME/.cache/v3compat/dr-$c
  cmake -S lab/nullclient -B /tmp/null-$n -DDynamoRIO_DIR=$DR/cmake >/dev/null && cmake --build /tmp/null-$n >/dev/null || exit 1
  RUN[$n.dr]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls --"
  RUN[$n.null]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls -c /tmp/null-$n/libnull.so --"
  ARMS="$ARMS $n.dr $n.null"
done
echo "arms: $ARMS"
gcc -O2 -pthread test/exit_faulting.c -o /tmp/exit_faulting || exit 1
mkdir -p lab-out/keep
symarg() { # pid: gdb's add-symbol-file for libdynamorio's debug file at its load address
  local base lib
  base=$(awk '/libdynamorio.so/ && $3 == "00000000" {print $1; exit}' /proc/$1/maps 2>/dev/null | cut -d- -f1)
  lib=$(awk '/libdynamorio.so/ {print $6; exit}' /proc/$1/maps 2>/dev/null)
  [ -n "$base" ] && [ -f "$lib.debug" ] && echo "-ex \"add-symbol-file $lib.debug -o $(printf '0x%x' $((0x$base - 0x71000000)))\""
}
one() { # arm scen args...
  arm=$1 scen=$2; shift 2
  ( exec ${RUN[$arm]} /tmp/exit_faulting "$@" ) >/dev/null 2>/tmp/xa.err &
  pid=$!
  for i in $(seq 500); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
  if kill -0 $pid 2>/dev/null; then
    { for t in /proc/$pid/task/*; do
        echo "== kstack ${t##*/} $(cut -d' ' -f3 $t/stat 2>/dev/null) syscall=$(cat $t/syscall 2>/dev/null)"
        sudo cat $t/stack 2>/dev/null | head -8; grep -E '^(SigQ|SigPnd|ShdPnd|SigBlk|SigCgt)' $t/status; done
      # Main waits in os_thread_suspend_common for one thread's ack: that thread and its suspend state.
      eval timeout 90 gdb -q -batch -p $pid $(symarg $pid) -ex "'thread 1'" \
        -ex "'frame function os_thread_suspend_common'" -ex "'p tr->id'" \
        -ex "'p *(os_thread_data_t *)tr->dcontext->os_field'" -ex "'thread apply all bt 20'" 2>&1 \
        | grep -vE '^(\[New LWP|Reading symbols|warning:)' | head -3000
      cat /tmp/xa.err; } > lab-out/keep/hang.$arm.$scen.$pid.txt 2>&1
    kill -9 $pid 2>/dev/null; wait $pid; rc=hang
  else
    wait $pid; rc=$?
  fi
  echo "@@RUN $arm $scen rc=$rc"
}
for i in $(seq $N); do
  for kind in ${XA_KINDS:-ill fpe}; do for ms in ${XA_MS:-1 20 200}; do for a in $ARMS; do
    one $a $kind.$ms $kind 8 $ms; done; done; done
done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'PY'
import sys, re, collections
c = collections.defaultdict(collections.Counter)
for l in open(sys.argv[1]):
    m = re.match(r'@@RUN (\S+) (\S+) rc=(\S+)', l)
    if m: c[m[1]][m[3]] += 1; c[m[1] + ' ' + m[2]][m[3]] += 1
for k in sorted(c):
    print(f'RESULT {k}: ' + ', '.join(f'{v} rc={rc}' for rc, v in sorted(c[k].items())) + f' of {sum(c[k].values())}')
PY
for f in lab-out/keep/hang.*; do [ -f "$f" ] || continue
  echo "RESULT $(basename $f): translate_sigcontext $(grep -c 'in translate_sigcontext' $f), os_end_process_first $(grep -c 'in os_end_process_first' $f)"
done
