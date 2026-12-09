#!/bin/bash
# stormab.sh N ARM=COMMIT...: storm48 (lab/defer/storm48o.c) under each fork commit, N rounds, arms and cells
# interleaved. Cells (CELLS env, default all): cl-timed, cl-unpaced (the client), dr-timed, dr-unpaced (DynamoRIO
# alone). timed: main joins for 2 s under the flood (natively 2 s); unpaced: 300 joins. Each run is killed at 60 s.
# Also lab/defer/hold48.c (mask, jmp: a thread leaves its handler with 48 blocked, by sigreturn or siglongjmp, and
# spins with 48s pending while main exits; pile,
# dr-pile: a thread blocking 48 flooded with thread-directed 48s for 3 s, for the memory bound; pilelim: the same under
# RLIMIT_SIGPENDING 1000).
# RESULT arm cell: runs under 20 s, 20-60 s (with their lengths), killed at 60 s; other failures by status; peak memory
# (VmHWM, MB) median and max; loss. RESULT arm cell sites: lab fork counters of each run's busiest thread, summed
# (bp: blocks, bpu: unblocks by draining, bpr: releases, bpx: releases skipped, bpm: sigreturn-mask releases,
# rs_*: releases by site, top: other syscall numbers:count; hdrop: drops at the per-process cap).
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
echo "sigpending limit $(ulimit -i)"
N=$1; shift; declare -A DR CL; ARMS=""
gcc -O2 -pthread lab/defer/storm48o.c -o /tmp/storm || exit 1
gcc -O2 -pthread lab/defer/hold48.c -o /tmp/hold48 || exit 1
gcc -O2 -pthread lab/defer/hold48b.c -o /tmp/hold48b || exit 1
gcc -O2 -pthread lab/defer/reroute.c -o /tmp/reroute && gcc -O2 -pthread lab/defer/leak.c -o /tmp/leak || exit 1
for e in "$@"; do n=${e%%=*}; c=${e#*=}
  [ $n = native ] && { ARMS="$ARMS native"; continue; }  # "native=-": the cells without DynamoRIO (cl- cells only)
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  { cmake -S /tmp/$n -B /tmp/$n/build && cmake --build /tmp/$n/build -j; } >/tmp/b-$n.log 2>&1 || { tail -20 /tmp/b-$n.log; echo "RESULT broken: $n build"; exit 1; }
  DR[$n]="$HOME/.cache/v3compat/dr-$c/bin64/drrun -no_enable_reset -no_ignore_syscalls --"; CL[$n]="/tmp/$n/build/inst/bin/v3compat-run --"
  ARMS="$ARMS $n"
done
declare -A cnt fast late killed codes hwm sent got sites
med() { tr ' ' '\n' | grep . | sort -n | awk '{a[NR]=$1} END{if (NR) print a[int((NR+1)/2)]; else print "-"}'; }
mx() { tr ' ' '\n' | grep . | sort -n | tail -1; }
T0=$SECONDS; CELLS=${CELLS:-cl-timed,cl-unpaced,dr-timed,dr-unpaced}
for i in $(seq $N); do [ $((SECONDS - T0)) -gt ${TMAX:-14400} ] && { echo "== stopped after round $((i-1))"; break; }
for a in $ARMS; do for cell in ${CELLS//,/ }; do
  case ${cell#*-} in unpaced) p="/tmp/storm 48";; timed) p="/tmp/storm 48 unpaced 2";; mask) p="/tmp/hold48 mask";; jmp) p="/tmp/hold48 jmp";; pile) p="/tmp/hold48 pile";; pilelim) p="prlimit --sigpending=1000 /tmp/hold48 pile";; rr48) p="/tmp/reroute 48";; rr10) p="/tmp/reroute 10";; rr35) p="/tmp/reroute 35";; leak) p="/tmp/leak";; maskb) p="/tmp/hold48b mask";; jmpb) p="/tmp/hold48b jmp";; esac
  if [ $a = native ]; then [ ${cell%%-*} = cl ] || continue; cmd="$p"
  elif [ ${cell%%-*} = cl ]; then cmd="${CL[$a]} $p"; else cmd="${DR[$a]} $p"; fi
  k="$a $cell"; cnt[$k]=$(( ${cnt[$k]:-0} + 1 ))
  t0=$(date +%s%N); $cmd >/tmp/o.txt 2>/tmp/e.txt </dev/null &
  d=$!; peak=0; el=0
  while kill -0 $d 2>/dev/null; do
    sleep 0.5; el=$(( ($(date +%s%N) - t0) / 1000000 ))
    for s in $(pgrep -x storm; pgrep -x hold48; pgrep -x reroute; pgrep -x leak; pgrep -x hold48b); do
      h=$(awk '/VmHWM/ {print $2}' /proc/$s/status 2>/dev/null); [ -n "$h" ] && [ $h -gt $peak ] && peak=$h
    done
    if [ $el -ge 60000 ]; then pkill -9 -x storm; pkill -9 -x hold48; pkill -9 -x reroute; pkill -9 -x leak; pkill -9 -x hold48b; kill -9 $d 2>/dev/null; break; fi
  done
  wait $d; rc=$?; el=$(( ($(date +%s%N) - t0) / 1000000 ))
  hwm[$k]="${hwm[$k]} $((peak / 1024))"
  if [ $el -ge 60000 ]; then killed[$k]=$(( ${killed[$k]:-0} + 1 )); echo "== $k run $i: killed at 60 s, VmHWM $((peak / 1024)) MB"
  else
    # storm's status 1 with FAIL is its loss, on every arm: counted in loss, not as a failure.
    if [ $rc != 0 ] && ! { [ $rc = 1 ] && grep -q '^FAIL' /tmp/o.txt; }; then codes[$k]="${codes[$k]} $rc"; echo "== $k run $i: rc=$rc at $el ms $(head -c 300 /tmp/o.txt /tmp/e.txt | tr '\n' ' ')"
    elif [ $rc = 0 ] && ! grep -q '^PASS' /tmp/o.txt; then codes[$k]="${codes[$k]} nopass"; fi
    if [ $el -lt 20000 ]; then fast[$k]=$(( ${fast[$k]:-0} + 1 ))
    else late[$k]="${late[$k]} $((el / 1000))"; echo "== $k run $i: ended at $el ms"; fi
  fi
  if read -r _ s _ g _ < <(grep -m1 '^sent' /tmp/o.txt); then sent[$k]=$(( ${sent[$k]:-0} + s )); got[$k]=$(( ${got[$k]:-0} + g )); fi
  # The busiest thread's last counters (the most receipts).
  l=$(grep -h '^LAB[PZ]' /tmp/e.txt | awk '{for (i=2;i<=NF;i++) if ($i ~ /^rec=/) {split($i,x,"="); if (x[2]+0 >= m) {m=x[2]+0; best=$0}}} END{print best}')
  if [ -n "$l" ]; then
    { [ $i -le 2 ] || [ $el -ge 20000 ]; } && echo "   $k run $i busiest: $l"
    sites[$k]=$(echo "${sites[$k]} $l" | tr ' ' '\n' | grep -E '^(bp|bpu|bpr|bpx|bpm|rs_[a-z]+|hdrop|max)=' | awk -F= '{if ($1=="max") {if ($2>m[$1]) m[$1]=$2} else m[$1]+=$2} END{for (f in m) printf "%s=%s ", f, m[f]}')
  fi
done; done; done
for k in "${!cnt[@]}"; do
  s=${sent[$k]:-0}; g=${got[$k]:-0}
  loss=$(awk -v s=$s -v g=$g 'BEGIN{printf "%.2f", s ? 100*(s-g)/s : 0}')
  echo "RESULT $k: ${cnt[$k]} runs; under 20 s ${fast[$k]:-0}; 20-60 s $(echo ${late[$k]} | wc -w) (s:${late[$k]:- none}); killed at 60 s ${killed[$k]:-0}; other failures by status:${codes[$k]:- none}; VmHWM MB med $(echo ${hwm[$k]} | med) max $(echo ${hwm[$k]} | mx); loss $loss%"
  [ -n "${sites[$k]}" ] && echo "RESULT $k sites: ${sites[$k]}"
done | sort
