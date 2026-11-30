#!/bin/bash
# prof.sh MODE REPS: where time goes with the shipped options (traces off).
#   ladder: DR alone / empty client / client, interleaved, plus release stats per workload (untimed run).
#   opts:   option variants under the client, interleaved.
#   ab:     /tmp/base (origin/main) against this build, interleaved.
#   perf:   flat and inclusive profiles under the client (untimed).
set -u
cd "$(dirname "$0")/.." || exit 1
MODE=${1:-ladder} REPS=${2:-3} WL=${WL:-"duck42 duckcomp node0 jitjs javaver javac java"}
grep -m1 'model name' /proc/cpuinfo; nproc
DR=$HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' cmake/FetchDynamoRIO.cmake)/
for c in nullclient countclient; do
  cmake -S lab/$c -B /tmp/$c-b -DDynamoRIO_DIR=${DR}cmake >/dev/null && cmake --build /tmp/$c-b >/dev/null || exit 1
done
RUN=$PWD/build/inst/bin/v3compat-run
DRO="-code_api -no_enable_reset -disable_traces -no_ignore_syscalls"
B=/tmp/bench; mkdir -p /tmp/jo
declare -A W=([duck42]="./duckdb -csv -noheader -c 'select 42'"
  [duckcomp]="./duckdb -csv -noheader -c 'select sum(range*range) from range(30000000)'"
  [node0]="node -e 0" [jitjs]="node bench/jit.js 8 1" [javaver]="java -XX:UseAVX=2 -version"
  [javac]="javac -J-XX:UseAVX=2 -d /tmp/jo bench/Bench.java" [java]="java -XX:UseAVX=2 -cp $B/classes Bench 8 1")
one() { # key cmd: wall (monotonic, ms resolution), user, sys, faults; digest of stdout
  rm -rf /tmp/jo; mkdir -p /tmp/jo
  local t0=$EPOCHREALTIME
  eval "/usr/bin/time -f '%U %S %F %R %c %w' -o /tmp/t timeout -k 10 1200 $2" >/tmp/o 2>/tmp/e; local rc=$?
  local wall=$(python3 -c "print('%.3f' % ($EPOCHREALTIME - $t0))")
  echo "RESULT $1 rc=$rc wall,user,sys,majflt,minflt,invcs,vcs=$wall $(tail -1 /tmp/t) out=$({ grep -vE '^(round|total|micro) ' /tmp/o | sed -E 's/[0-9]+\.[0-9]+ (s|ms)//g'; cat /tmp/jo/*.class 2>/dev/null; } | sha256sum | cut -c1-10)"
}
case $MODE in
ladder)
  for w in $WL; do one "native $w" "${W[$w]}"; done
  for w in $WL; do
    eval "timeout 1200 env V3COMPAT_DR_OPTS=-rstats_to_stderr $RUN -- ${W[$w]}" >/dev/null 2>/tmp/e
    grep -E 'Basic block|Fcache exits|signals|System calls|mmaps|munmaps|Peak (heap|total memory|threads|fcache combined)|Threads ever' /tmp/e | sed "s/^ */RESULT rstats $w: /"
    eval "timeout 1200 ${DR}bin64/drrun $DRO -c /tmp/countclient-b/libcount.so -- ${W[$w]}" >/dev/null 2>/tmp/e
    echo "RESULT count $w $(grep COUNT /tmp/e | tr '\n' ' ')"
  done
  declare -A C=([dr]="${DR}bin64/drrun $DRO --" [null]="${DR}bin64/drrun $DRO -c /tmp/nullclient-b/libnull.so --" [client]="$RUN --")
  for r in $(seq $REPS); do for w in $WL; do for c in dr null client; do
    one "ladder $w $c rep=$r" "${C[$c]} ${W[$w]}"
  done; done; done ;;
opts)
  # OPTS="name=options;name=options"; base is the shipped set.
  IFS=';' read -ra SETS <<< "${OPTS:-base=}"
  for r in $(seq $REPS); do for w in $WL; do for s in "${SETS[@]}"; do
    one "opt $w ${s%%=*} rep=$r" "env V3COMPAT_DR_OPTS='${s#*=}' $RUN -- ${W[$w]}"
  done; done; done ;;
attr)
  # Untimed attribution: rebuilds of non-module blocks, and java -version without cache consistency.
  for w in $WL; do for o in "" "-no_hw_cache_consistency"; do
    eval "timeout 1200 ${DR}bin64/drrun $DRO $o -c /tmp/countclient-b/libcount.so -- ${W[$w]}" >/dev/null 2>/tmp/e
    echo "RESULT count $w o=$o rc=$? $(grep COUNT /tmp/e | tr '\n' ' ')"
    eval "timeout 1200 env V3COMPAT_DR_OPTS='-rstats_to_stderr $o' $RUN -- ${W[$w]}" >/tmp/o 2>/tmp/e; rc=$?
    echo "RESULT rstats $w o=$o rc=$rc out=$(grep -vE '^(round|total|micro) ' /tmp/o | sed -E 's/[0-9]+\.[0-9]+ (s|ms)//g' | sha256sum | cut -c1-10) $(grep -E 'Basic block|Fcache exits|signals delivered|System calls, pre|mmaps' /tmp/e | sed -E 's/ +:? +/=/g' | tr '\n' ' ')"
  done; done
  sudo apt-get install -y -qq linux-tools-common linux-tools-$(uname -r) >/dev/null 2>&1 || sudo apt-get install -y -qq linux-tools-generic >/dev/null 2>&1
  sudo sysctl -q kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0
  PERF=$(ls /usr/lib/linux-tools/*/perf 2>/dev/null | tail -1); PERF=${PERF:-perf}
  $PERF buildid-cache -a ${DR}lib64/release/libdynamorio.so.debug 2>/dev/null
  mkdir -p lab-out/perf
  for w in javaver javac; do
    case $w in javac) G=100;; *) G=2000;; esac
    eval "$PERF record -q -F $G -e cpu-clock --call-graph dwarf,16384 -o /tmp/g.data -- $RUN -- ${W[$w]}" >/dev/null 2>/dev/null
    $PERF report -i /tmp/g.data --stdio --no-children -S d_r_mutex_lock,common_heap_alloc,d_r_read_lock -G 2>/dev/null | head -300 > lab-out/perf/$w-locks.txt
    $PERF report -i /tmp/g.data --stdio --children --sort sym -g none 2>/dev/null | grep -E '^ +[0-9]' | head -200 > lab-out/perf/$w-children.txt
    grep -E ' (handle_modified_code|check_for_modified_code|flush_fragments_in_region_start|flush_fragments_in_region_finish|vm_area_unlink_fragments|main_signal_handler_C|build_basic_block_fragment|d_r_mutex_lock|record_translation_info|nop_pad_ilist|event_app2app)$' lab-out/perf/$w-children.txt | sed "s/^/RESULT incl $w /"
    eval "$PERF record -q -F $G -e cpu-clock --call-graph dwarf,16384 -o /tmp/g.data -- env V3COMPAT_DR_OPTS=-no_hw_cache_consistency $RUN -- ${W[$w]}" >/dev/null 2>/dev/null
    $PERF report -i /tmp/g.data --stdio --children --sort sym -g none 2>/dev/null | grep -E '^ +[0-9]' | head -200 > lab-out/perf/$w-nohwcc-children.txt
    rm -f /tmp/g.data
  done ;;
optc)
  # opts, plus one untimed count of rebuilt non-module blocks per option set first.
  IFS=';' read -ra SETS <<< "${OPTS:-base=}"
  for w in $WL; do for st in "${SETS[@]}"; do
    eval "timeout 1200 ${DR}bin64/drrun $DRO ${st#*=} -c /tmp/countclient-b/libcount.so -- ${W[$w]}" >/dev/null 2>/tmp/e
    echo "RESULT count $w ${st%%=*} rc=$? $(grep COUNT /tmp/e | tr '\n' ' ')"
  done; done
  for r in $(seq $REPS); do for w in $WL; do for st in "${SETS[@]}"; do
    one "opt $w ${st%%=*} rep=$r" "env V3COMPAT_DR_OPTS='${st#*=}' $RUN -- ${W[$w]}"
  done; done; done ;;
ab)
  # base (/tmp/base, origin/main) against this branch, interleaved per rep.
  declare -A R=([base]=/tmp/base/build/inst/bin/v3compat-run [new]=$RUN)
  for r in $(seq $REPS); do for w in $WL; do for c in base new; do
    one "ab $w $c rep=$r" "${R[$c]} -- ${W[$w]}"
  done; done; done ;;
perf)
  sudo apt-get install -y -qq linux-tools-common linux-tools-$(uname -r) >/dev/null 2>&1 || sudo apt-get install -y -qq linux-tools-generic >/dev/null 2>&1
  sudo sysctl -q kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0
  PERF=$(ls /usr/lib/linux-tools/*/perf 2>/dev/null | tail -1); PERF=${PERF:-perf}
  $PERF buildid-cache -a ${DR}lib64/release/libdynamorio.so.debug 2>/dev/null
  mkdir -p lab-out/perf
  for w in $WL; do
    case $w in javac|java|jitjs) F=500 G=100;; *) F=10000 G=2000;; esac
    eval "$PERF record -q -F $F -e cpu-clock -o /tmp/p.data -- $RUN -- ${W[$w]}" >/dev/null 2>/dev/null
    $PERF report -i /tmp/p.data --stdio --no-children --sort dso,sym 2>/dev/null > lab-out/perf/$w-flat.txt
    $PERF report -i /tmp/p.data --stdio --no-children --sort dso 2>/dev/null | grep -E '^ +[0-9]' | head -8 | sed "s/^/RESULT dso $w /"
    grep -E '^ +[0-9]' lab-out/perf/$w-flat.txt | head -40 | sed "s/^/RESULT flat $w /"
    eval "$PERF record -q -F $G -e cpu-clock --call-graph dwarf,16384 -o /tmp/g.data -- $RUN -- ${W[$w]}" >/dev/null 2>/dev/null
    $PERF report -i /tmp/g.data --stdio --children --sort sym -g none 2>/dev/null | grep -E '^ +[0-9]' | head -150 > lab-out/perf/$w-children.txt
    head -70 lab-out/perf/$w-children.txt | sed "s/^/RESULT incl $w /"
    rm -f /tmp/g.data /tmp/p.data
  done ;;
esac
