#!/bin/bash
# deferab.sh N BASE FIX DIAG: the receive defer (fork commits BASE, FIX and its counter twin DIAG), N rounds,
# interleaved with native. storm48 (sequence-numbered) unpaced and paced, under the client (cl) and DynamoRIO alone
# (dr). RESULT arm cell: ok of N, by status; loss = (sent - got) / sent over the runs that ended; inv = arrivals
# below the highest seen yet, per run; for DIAG the defer counters summed (def, ovf: dropped on a full array, drop:
# every 48 dropped at receipt; maxdef: most slots used at once in a thread).
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A DR CL; ARMS="native"
gcc -O2 -pthread lab/defer/storm48o.c -o /tmp/storm || exit 1
for e in base=$1 fix=$2 diag=$3; do n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  DR[$n]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CL[$n]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n"
done
declare -A ok cnt codes sent got inv ends def ovf drop maxdef
for i in $(seq $N); do for a in $ARMS; do
  for cell in cl-unpaced dr-unpaced cl-paced dr-paced; do
    [ $a = native ] && [ ${cell%%-*} = dr ] && continue
    p=""; [ ${cell#*-} = paced ] && p=paced
    if [ $a = native ]; then cmd="/tmp/storm 48 $p"; c2=${cell#*-}
    elif [ ${cell%%-*} = cl ]; then cmd="${CL[$a]} /tmp/storm 48 $p"; c2=$cell
    else cmd="${DR[$a]} /tmp/storm 48 $p"; c2=$cell; fi
    k="$a $c2"; cnt[$k]=$(( ${cnt[$k]:-0} + 1 ))
    timeout -s KILL 60 $cmd >/tmp/o.txt 2>/tmp/e.txt </dev/null; rc=$?
    if [ $rc = 0 ] && grep -q '^PASS' /tmp/o.txt; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
    else codes[$k]="${codes[$k]} $rc"; fi
    if read -r _ s _ g _ v < <(grep -m1 '^sent' /tmp/o.txt); then
      sent[$k]=$(( ${sent[$k]:-0} + s )); got[$k]=$(( ${got[$k]:-0} + g )); inv[$k]=$(( ${inv[$k]:-0} + v )); ends[$k]=$(( ${ends[$k]:-0} + 1 ))
    fi
    for f in def ovf drop; do
      x=$(grep -o " $f=[0-9]*" /tmp/e.txt | cut -d= -f2 | awk '{t+=$1} END{print t+0}')
      eval "$f[\$k]=\$(( \${$f[\$k]:-0} + x ))"
    done
    m=$(grep -o " maxdef=[0-9]*" /tmp/e.txt | cut -d= -f2 | sort -n | tail -1); m=${m:-0}
    [ $m -gt ${maxdef[$k]:-0} ] && maxdef[$k]=$m
    [ $rc = 0 ] || echo "== $k run $i: rc=$rc $(grep '^sent' /tmp/o.txt) $(grep -v '^LAB' /tmp/e.txt | head -c 200 | tr '\n' ' ')"
  done
done; done
for k in "${!cnt[@]}"; do
  s=${sent[$k]:-0}; g=${got[$k]:-0}; e=${ends[$k]:-0}
  loss=$(awk -v s=$s -v g=$g 'BEGIN{printf "%.2f", s ? 100*(s-g)/s : 0}')
  iv=$(awk -v v=${inv[$k]:-0} -v e=$e 'BEGIN{printf "%.1f", e ? v/e : 0}')
  echo "RESULT $k: ${ok[$k]:-0} of ${cnt[$k]} ok (failures by status:${codes[$k]}); loss $loss% (sent $s got $g, $e ended); inv/run $iv; def ${def[$k]} maxdef ${maxdef[$k]:-0} ovf ${ovf[$k]} drop ${drop[$k]}"
done | sort
