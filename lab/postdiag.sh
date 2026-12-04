#!/bin/bash
# postdiag.sh N [MODES]: te_sig's post cells (a thread faults 1 ms after main's _exit(3); natively 3) and their vfork
# variants, N runs per cell, arm and mode, interleaved. Arms: native, fix (this branch's pin) and each EXTRA
# NAME=COMMIT (lab/arms.sh). MODES (default "dr null"): dr is DynamoRIO alone, null the empty client, client ours.
# An arm named diag* runs with TE_STAMP=1 (its fork prints @@TEX lines). A run alive after 30 s is a hang: its
# threads' kernel state and stacks are kept, then it is killed (rc=hang). Wrong runs keep their stderr and core class.
. lab/arms.sh
srcdir_of() { [ $1 = fix ] && echo . || echo /tmp/$1; }
drdir() { echo $HOME/.cache/v3compat/dr-$(pin $1); }
grep -m1 "model name" /proc/cpuinfo; uname -r; nproc
N=${1:-10}; MODES=${2:-dr null}
sudo apt-get install -y -qq elfutils >/dev/null 2>&1
gcc -O2 -pthread lab/te_sig.c -o /tmp/te_sig || exit 1
declare -A R
for a in $ARMS; do
  [ $a = native ] && { R[native.-]=""; continue; }
  src=$(srcdir_of $a); DR=$(drdir $src)
  cmake -S lab/nullclient -B /tmp/null-$a -DDynamoRIO_DIR=$DR/cmake >/dev/null && cmake --build /tmp/null-$a >/dev/null || exit 1
  for m in $MODES; do case $m in
    dr) R[$a.$m]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls --" ;;
    null) R[$a.$m]="$DR/bin64/drrun -no_enable_reset -no_ignore_syscalls -c /tmp/null-$a/libnull.so --" ;;
    client) R[$a.$m]="${RUN[$a]}" ;;
  esac; done
done
CD=/tmp/pd-core; mkdir -p $CD lab-out/keep; sudo sysctl -q kernel.core_pattern="$CD/core.%p"
sudo sysctl -q kernel.yama.ptrace_scope=0
tree() { local p=$1; echo $p; for c in $(pgrep -P $p); do tree $c; done; }
hangdump() { # pid file
  for p in $(tree $1); do
    echo "== pid $p $(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | cut -c1-200)"
    for t in /proc/$p/task/*; do
      echo "-- tid ${t##*/} $(cut -d' ' -f3 $t/stat 2>/dev/null) wchan=$(cat $t/wchan 2>/dev/null) syscall=$(cat $t/syscall 2>/dev/null)"
    done
    base=$(awk '/libdynamorio.so/ && $3 == "00000000" {print $1; exit}' /proc/$p/maps 2>/dev/null | cut -d- -f1)
    lib=$(awk '/libdynamorio.so/ {print $6; exit}' /proc/$p/maps 2>/dev/null)
    sym=""
    if [ -n "$base" ] && [ -f "$lib.debug" ]; then
      sym="-ex \"add-symbol-file $lib.debug -o $(printf '0x%x' $((0x$base - 0x71000000)))\""
    fi
    eval timeout 60 gdb -q -batch -p $p $sym -ex "'info threads'" -ex "'thread apply all bt 25'" 2>&1 | grep -vE '^(\[New LWP|Reading symbols|warning:)' | head -1500
  done > $2
}
one() { # arm mode scen args...
  arm=$1 mode=$2 scen=$3; shift 3
  rm -f $CD/core.*
  st=""; [[ $arm == diag* ]] && st=1
  ( ulimit -c unlimited; TE_STAMP=$st exec ${R[$arm.$mode]} /tmp/te_sig "$@" ) >/tmp/pd.out 2>/tmp/pd.err &
  pid=$!
  for i in $(seq 300); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
  if kill -0 $pid 2>/dev/null; then
    h=lab-out/keep/hang.$arm.$mode.$scen.$pid
    hangdump $pid $h.txt; cp /tmp/pd.err $h.err
    for p in $(tree $pid); do kill -9 $p 2>/dev/null; done
    wait $pid; rc=hang
  else
    wait $pid; rc=$?
  fi
  c=$(ls $CD/core.* 2>/dev/null | head -1); cls="CLS none"
  dbg=-; [ $arm != native ] && dbg=$(drdir $(srcdir_of $arm))/lib64/release/libdynamorio.so.debug
  [ -n "$c" ] && cls=$(python3 lab/texclass.py $c /tmp/te_sig $dbg /tmp/pd.err /tmp/pd.out | head -1)
  if [ "$rc" != 3 ] && [ $arm != native ]; then
    k=lab-out/keep/wrong.$arm.$mode.$scen.$RANDOM
    { echo "rc=$rc $cls"; cat /tmp/pd.err; } > $k.txt
  fi
  rm -f $CD/core.*
  echo "@@RUN $arm.$mode $scen rc=$rc $cls"
}
for i in $(seq $N); do
  for kind in segv abrt bus ill fpe ksegv; do
    for a in $ARMS; do for m in $MODES; do [ $a = native ] && [ $m != dr ] && continue; [ $a = native ] && m=-
      one $a $m $kind.post 64 300 post $kind; done; done
  done
  for kind in segv abrt ill ksegv; do
    for a in $ARMS; do for m in $MODES; do [ $a = native ] && [ $m != dr ] && continue; [ $a = native ] && m=-
      one $a $m $kind.post.vfork 64 300 post $kind vfork; done; done
  done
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
