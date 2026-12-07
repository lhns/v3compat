#!/bin/bash
# deferab.sh N BASE FIX DIAG: the receive defer (fork commits BASE, FIX and its counter twin DIAG), N rounds,
# interleaved with native. storm48 (sequence-numbered), under the client (cl) and DynamoRIO alone (dr):
#   unpaced: main does 300 joins under the flood; the run lasts as long as that takes (its length is the point);
#   timed:   unpaced, main joins for 2 s, so the length does not depend on delivery speed (correctness);
#   paced:   one in flight at a time.
# RESULT arm cell: ok of N, by status; loss = (sent - got) / sent over the runs that ended; inv = arrivals below the
# highest seen yet, per run; ms (main's time for its joins) median and max, sent median, got/s over the runs that
# ended; for DIAG the defer counters summed (def, ovf: dropped on a full array, drop: every 48 dropped at receipt;
# maxdef: most slots used at once in a thread; shed, unshed: the shed latch set and cleared; from the exit lines). RESULT arm selfsig: microseconds per delivery of a signal a thread
# sends itself (median), the cost of one delivery.
# RESULT arm cell maxpend: with lab fork commits' counters, each run's status and the most entries pending in one thread.
# CELLS (env, comma-separated) limits the cells; DIAG may be "-" to leave that arm out; rounds stop after 230 minutes (RESULT still printed).
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
N=$1; shift; declare -A DR CL; ARMS="native"
gcc -O2 -pthread lab/defer/storm48o.c -o /tmp/storm || exit 1
gcc -O2 lab/defer/selfsig.c -o /tmp/selfsig || exit 1
for e in base=$1 fix=$2 diag=$3; do n=${e%%=*}; c=${e#*=}; [ "$c" = - ] && continue
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  DR[$n]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CL[$n]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n"
done
declare -A ok cnt codes sent got inv ends def ovf drop shed unshed maxdef mss sents gms us mp
med() { tr ' ' '\n' | grep . | sort -n | awk '{a[NR]=$1} END{if (NR) print a[int((NR+1)/2)]; else print "-"}'; }
mx() { tr ' ' '\n' | grep . | sort -n | tail -1; }
T0=$SECONDS; CELLS=${CELLS:-cl-unpaced,dr-unpaced,cl-timed,dr-timed,cl-paced,dr-paced}
for i in $(seq $N); do [ $((SECONDS - T0)) -gt 13800 ] && { echo "== stopped after round $((i-1))"; break; }; for a in $ARMS; do
  if [ $a = native ]; then us[$a]="${us[$a]} $(/tmp/selfsig | awk '{print $4}')"
  else us[$a]="${us[$a]} $(timeout -s KILL 60 ${DR[$a]} /tmp/selfsig | awk '{print $4}')"; fi
  for cell in ${CELLS//,/ }; do
    [ $a = native ] && [ ${cell%%-*} = dr ] && continue
    case ${cell#*-} in unpaced) p="";; timed) p="unpaced 2";; paced) p=paced;; esac
    if [ $a = native ]; then cmd="/tmp/storm 48 $p"; c2=${cell#*-}
    elif [ ${cell%%-*} = cl ]; then cmd="${CL[$a]} /tmp/storm 48 $p"; c2=$cell
    else cmd="${DR[$a]} /tmp/storm 48 $p"; c2=$cell; fi
    k="$a $c2"; cnt[$k]=$(( ${cnt[$k]:-0} + 1 ))
    timeout -s KILL 60 $cmd >/tmp/o.txt 2>/tmp/e.txt </dev/null; rc=$?
    if [ $rc = 0 ] && grep -q '^PASS' /tmp/o.txt; then ok[$k]=$(( ${ok[$k]:-0} + 1 ))
    else codes[$k]="${codes[$k]} $rc"; fi
    if read -r _ s _ g _ v _ j _ m < <(grep -m1 '^sent' /tmp/o.txt); then
      sent[$k]=$(( ${sent[$k]:-0} + s )); got[$k]=$(( ${got[$k]:-0} + g )); inv[$k]=$(( ${inv[$k]:-0} + v )); ends[$k]=$(( ${ends[$k]:-0} + 1 ))
      mss[$k]="${mss[$k]} $m"; sents[$k]="${sents[$k]} $s"; gms[$k]=$(( ${gms[$k]:-0} + m ))
    fi
    for f in def ovf drop shed unshed; do
      x=$(grep '^LABZ' /tmp/e.txt | grep -o " $f=[0-9]*" | cut -d= -f2 | awk '{t+=$1} END{print t+0}')
      eval "$f[\$k]=\$(( \${$f[\$k]:-0} + x ))"
    done
    m=$(grep -o " maxdef=[0-9]*" /tmp/e.txt | cut -d= -f2 | sort -n | tail -1); m=${m:-0}
    [ $m -gt ${maxdef[$k]:-0} ] && maxdef[$k]=$m
    m=$(grep -o ' max=[0-9]*' /tmp/e.txt | cut -d= -f2 | sort -n | tail -1); [ -n "$m" ] && mp[$k]="${mp[$k]} $rc:$m"
    [ $rc = 0 ] || echo "== $k run $i: rc=$rc $(grep '^sent' /tmp/o.txt) $(grep -v '^LAB' /tmp/e.txt | head -c 200 | tr '\n' ' ')"
  done
done; done
for k in "${!cnt[@]}"; do
  s=${sent[$k]:-0}; g=${got[$k]:-0}; e=${ends[$k]:-0}
  loss=$(awk -v s=$s -v g=$g 'BEGIN{printf "%.2f", s ? 100*(s-g)/s : 0}')
  iv=$(awk -v v=${inv[$k]:-0} -v e=$e 'BEGIN{printf "%.1f", e ? v/e : 0}')
  gps=$(awk -v g=$g -v m=${gms[$k]:-0} 'BEGIN{printf "%.0f", m ? 1000*g/m : 0}')
  echo "RESULT $k: ${ok[$k]:-0} of ${cnt[$k]} ok (failures by status:${codes[$k]}); loss $loss% (sent $s got $g, $e ended); inv/run $iv; ms med $(echo ${mss[$k]} | med) max $(echo ${mss[$k]} | mx); sent med $(echo ${sents[$k]} | med); got/s $gps; def ${def[$k]} maxdef ${maxdef[$k]:-0} ovf ${ovf[$k]} drop ${drop[$k]} shed ${shed[$k]} unshed ${unshed[$k]}"
done | sort
for k in "${!mp[@]}"; do echo "RESULT $k maxpend (rc:most pending in a thread, LAB counters):${mp[$k]}"; done | sort
for a in $ARMS; do echo "RESULT $a selfsig: us/delivery med $(echo ${us[$a]} | med) (runs:${us[$a]})"; done
