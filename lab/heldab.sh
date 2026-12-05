#!/bin/bash
# heldab.sh N BASE FIX: the process's held list (fork commits BASE and FIX), N runs each, interleaved. Cells, under the
# client (cl) and DynamoRIO alone (dr): suspend_sig wait 48, joinwait (main in pthread_join, a thread in
# sigtimedwait({48}), kill(pid, 48)), sigwaitall, vfork_sig, heldintr (a pipe read or accept while 48s every thread
# blocks arrive: 1 is EINTR, 3 a lost one); storm48 unpaced and paced under DynamoRIO alone.
# RESULT arm cell: ok of N, by status.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A DR CL; ARMS=""
for p in joinwait storm48 sigwaitall heldintr; do gcc -O2 -pthread lab/held/$p.c -o /tmp/$p || exit 1; done
for e in base=$1 fix=$2; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  DR[$n]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CL[$n]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n"
done
declare -A ok cnt codes
for i in $(seq $N); do for a in $ARMS; do T=/tmp/$a/build/test
  for cell in cl-swait48 dr-swait48 cl-joinwait dr-joinwait cl-sigwaitall dr-sigwaitall cl-vfork dr-vfork dr-storm dr-storm-paced cl-intr-read dr-intr-read cl-intr-accept dr-intr-accept; do
    case $cell in
      cl-swait48) cmd="${CL[$a]} $T/suspend_sig wait 48";;
      dr-swait48) cmd="${DR[$a]} $T/suspend_sig wait 48";;
      cl-joinwait) cmd="${CL[$a]} /tmp/joinwait";;
      dr-joinwait) cmd="${DR[$a]} /tmp/joinwait";;
      cl-sigwaitall) cmd="${CL[$a]} /tmp/sigwaitall";;
      dr-sigwaitall) cmd="${DR[$a]} /tmp/sigwaitall";;
      cl-vfork) cmd="${CL[$a]} $T/vfork_sig_dyn";;
      dr-vfork) cmd="${DR[$a]} $T/vfork_sig_dyn";;
      dr-storm) cmd="${DR[$a]} /tmp/storm48 48";;
      dr-storm-paced) cmd="${DR[$a]} /tmp/storm48 48 paced";;
      cl-intr-read) cmd="${CL[$a]} /tmp/heldintr read";;
      dr-intr-read) cmd="${DR[$a]} /tmp/heldintr read";;
      cl-intr-accept) cmd="${CL[$a]} /tmp/heldintr accept";;
      dr-intr-accept) cmd="${DR[$a]} /tmp/heldintr accept";;
    esac
    k="$a $cell"; cnt[$k]=$(( ${cnt[$k]:-0} + 1 ))
    timeout -s KILL 60 $cmd >/tmp/o.txt 2>/tmp/e.txt </dev/null; rc=$?
    if [ $rc = 0 ] && grep -q '^PASS' /tmp/o.txt; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
    else codes[$k]="${codes[$k]} $rc"
      echo "== $k run $i: rc=$rc $(grep 'FAIL\|sent' /tmp/o.txt | head -2 | tr '\n' ' ') $(head -c 200 /tmp/e.txt | tr '\n' ' ')"
    fi
  done
done; done
for k in "${!cnt[@]}"; do echo "RESULT $k: ${ok[$k]:-0} of ${cnt[$k]} ok (failures by status:${codes[$k]})"; done | sort
