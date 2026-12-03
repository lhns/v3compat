#!/bin/bash
# posthang.sh ROUNDS [POSTMS]: te_sig's post cells (a thread faults POSTMS ms, default 30, after main's go; main then
# _exits with 3, natively 3) with and without a vfork child, on DynamoRIO alone, the null client and the client, with
# native, interleaved. A run alive after 50 s is a hang: each thread's kernel stack, procdump.py and gdb's backtraces
# (with the addresses of DynamoRIO's heap rwlocks, to name a lock in a frame) are kept, then it is killed (rc=hang).
grep -m1 "model name" /proc/cpuinfo; uname -r; nproc
R=${1:-10}; export TE_POSTMS=${2:-30}
sudo apt-get install -y -qq elfutils >/dev/null 2>&1
DR=$HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' cmake/FetchDynamoRIO.cmake)
DRDBG=$DR/lib64/release/libdynamorio.so.debug
gcc -O2 -pthread lab/te_sig.c -o /tmp/te_sig || exit 1
cmake -S lab/nullclient -B /tmp/null -DDynamoRIO_DIR=$DR/cmake >/dev/null && cmake --build /tmp/null >/dev/null || exit 1
declare -A RUN=([native]="" [dr]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls --"
  [null]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls -c /tmp/null/libnull.so --"
  [client]="$PWD/build/inst/bin/v3compat-run --")
CD=/tmp/ph-core; mkdir -p $CD lab-out/keep; sudo sysctl -q kernel.core_pattern="$CD/core.%p"
sudo sysctl -q kernel.yama.ptrace_scope=0
# DynamoRIO's rwlocks that live in its heap: a lock address in a frame matches one of these.
LOCKS=/tmp/locks.gdb
for v in executable_areas dynamo_areas all_memory_areas written_areas futureexec_areas app_flushed_areas \
  pretend_writable_areas emulate_write_areas fcache_unit_areas landing_pad_areas loaded_module_areas modlist_areas \
  native_exec_areas coarse_stub_areas d_r_rseq_areas IAT_areas patch_proof_areas; do
  echo "printf \"LOCK $v %p\\n\", &$v->lock"
done > $LOCKS
for v in shared_bb shared_trace shared_future; do echo "printf \"LOCK $v %p\\n\", &$v->rwlock"; done >> $LOCKS
for v in fd_table sigfd_table rseq_cs_table native_ret_table native_mbr_table; do
  echo "printf \"LOCK $v %p\\n\", &$v->rwlock"
done >> $LOCKS
symarg() { # pid: gdb's add-symbol-file for libdynamorio's debug file at its load address
  local base lib
  base=$(awk '/libdynamorio.so/ && $3 == "00000000" {print $1; exit}' /proc/$1/maps 2>/dev/null | cut -d- -f1)
  lib=$(awk '/libdynamorio.so/ {print $6; exit}' /proc/$1/maps 2>/dev/null)
  [ -n "$base" ] && [ -f "$lib.debug" ] && echo "-ex \"add-symbol-file $lib.debug -o $(printf '0x%x' $((0x$base - 0x71000000)))\""
}
gdbdump() { # pid cmds...: gdb with DynamoRIO's symbols, the lock table (one -ex each: a missing symbol skips only
  # its line), then cmds
  local p=$1 s l=""; shift; s=$(symarg $p)
  while read -r c; do l="$l -ex '$c'"; done < $LOCKS
  eval timeout 90 gdb -q -batch -p $p $s $l "$@" 2>&1 | grep -vE '^(\[New LWP|Reading symbols|warning:)' | head -3000
}
# Name the rwlocks once on a live run: their addresses and low 20 bits.
( TE_STAMP= exec ${RUN[dr]} /tmp/te_sig 64 5000 post segv >/dev/null 2>&1 ) & lp=$!
sleep 3; gdbdump $lp | grep '^LOCK' \
  | python3 -c 'import sys
for l in sys.stdin:
    _, n, a = l.split()
    print(f"RESULT lock {n} {a} low20={int(a, 16) & 0xfffff:#07x}")' | tee lab-out/locks.txt
kill -9 $lp 2>/dev/null; wait $lp 2>/dev/null
tree() { local p=$1; echo $p; for c in $(pgrep -P $p); do tree $c; done; }
hangdump() { # pid
  for p in $(tree $1); do
    echo "== pid $p $(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | cut -c1-200)"
    for t in /proc/$p/task/*; do
      echo "== kstack ${t##*/} $(cat $t/comm 2>/dev/null) $(cut -d' ' -f3 $t/stat 2>/dev/null) syscall=$(cat $t/syscall 2>/dev/null)"
      sudo cat $t/stack 2>/dev/null | head -12
    done
    sudo DRDBG=$DRDBG python3 lab/procdump.py $p
  done
  # gdb last: it cannot attach to a group with a thread in vfork, and attaching can disturb the others.
  for p in $(tree $1); do echo "== gdb $p"; gdbdump $p -ex "'info threads'" -ex "'thread apply all bt 30'"; done
}
one() { # mode scen args...
  mode=$1 scen=$2; shift 2
  rm -f $CD/core.*
  ( ulimit -c unlimited; exec ${RUN[$mode]} /tmp/te_sig "$@" ) >/tmp/ph.out 2>/tmp/ph.err &
  pid=$!
  for i in $(seq 500); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
  if kill -0 $pid 2>/dev/null; then
    h=lab-out/keep/hang.$mode.$scen.$pid
    hangdump $pid > $h.txt 2>&1; cp /tmp/ph.err $h.err
    for p in $(tree $pid); do kill -9 $p 2>/dev/null; done
    wait $pid; rc=hang
  else
    wait $pid; rc=$?
  fi
  c=$(ls $CD/core.* 2>/dev/null | head -1); cls="CLS none"
  dbg=-; [ $mode != native ] && dbg=$DRDBG
  [ -n "$c" ] && cls=$(python3 lab/texclass.py $c /tmp/te_sig $dbg /tmp/ph.err /tmp/ph.out | head -1)
  if [ "$rc" != 3 ] && [ $mode != native ]; then
    { echo "rc=$rc $cls"; cat /tmp/ph.err; } > lab-out/keep/wrong.$mode.$scen.$RANDOM.txt
  fi
  rm -f $CD/core.*
  echo "@@RUN $mode $scen rc=$rc $cls"
}
for r in $(seq $R); do
  for kind in segv abrt bus ill fpe ksegv; do for m in native dr null client; do
    one $m $kind.post 64 300 post $kind; done; done
  for kind in segv abrt ill fpe ksegv; do for m in native dr null client; do
    one $m $kind.post.vfork 64 300 post $kind vfork; done; done
done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'EOF'
import sys, re, collections
c = collections.defaultdict(collections.Counter)
for l in open(sys.argv[1]):
    m = re.match(r'@@RUN (\S+) (\S+) rc=(\S+)', l)
    if m: c[m[1]][m[3]] += 1; c[m[1] + ' ' + m[2]][m[3]] += 1
for k in sorted(c):
    print(f'RESULT {k}: ' + ', '.join(f'{v} rc={rc}' for rc, v in sorted(c[k].items())) + f' of {sum(c[k].values())}')
EOF
