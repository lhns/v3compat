#!/bin/bash
# vfsig.sh N BASE FIX: the vfork_sig cells (client: dynamic, static, dynamic with term; DynamoRIO alone: dynamic) on
# fork commits BASE and FIX, N runs each, interleaved. RESULT arm cell: ok of N, by status.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A DR CL; ARMS=""
for e in base=$1 fix=$2; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  DR[$n]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CL[$n]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n"
done
declare -A ok cnt codes
for i in $(seq $N); do for a in $ARMS; do T=/tmp/$a/build/test
  for cell in cl-dyn cl-static cl-term dr-dyn; do
    case $cell in
      cl-dyn) cmd="${CL[$a]} $T/vfork_sig_dyn"; want=PASS;;
      cl-static) cmd="${CL[$a]} $T/vfork_sig_static"; want=PASS;;
      cl-term) cmd="${CL[$a]} $T/vfork_sig_dyn term"; want=TERM;;
      dr-dyn) cmd="${DR[$a]} $T/vfork_sig_dyn"; want=PASS;;
    esac
    k="$a $cell"; cnt[$k]=$(( ${cnt[$k]:-0} + 1 ))
    timeout -s KILL 60 $cmd >/tmp/o.txt 2>/tmp/e.txt </dev/null; rc=$?
    if { [ $want = PASS ] && [ $rc = 0 ] && grep -q '^PASS' /tmp/o.txt; } ||
       { [ $want = TERM ] && [ $rc = 143 ] && ! grep -q FAIL /tmp/o.txt && grep -q "parent's handler survives" /tmp/o.txt; }; then
      ok[$k]=$(( ${ok[$k]:-0} + 1 ))
    else codes[$k]="${codes[$k]} $rc"
      echo "== $k run $i: rc=$rc $(grep FAIL /tmp/o.txt | head -2 | tr '\n' ' ') $(head -c 200 /tmp/e.txt | tr '\n' ' ')"
    fi
  done
done; done
for k in "${!cnt[@]}"; do echo "RESULT $k: ${ok[$k]:-0} of ${cnt[$k]} ok (failures by status:${codes[$k]})"; done | sort
