#!/bin/bash
# sigtest.sh N SRC...: each test (one check per line ending ok or FAIL, PASS last) per arm of lab/arms.sh, N runs each,
# interleaved. Per test and arm: runs not PASS; per failing check, how often it failed and one example line.
grep -m1 "model name" /proc/cpuinfo
N=${1:-10}; shift
source lab/arms.sh
for src in "$@"; do gcc -O2 -pthread $src -o /tmp/$(basename $src .c) || exit 1; done
for i in $(seq $N); do for src in "$@"; do t=$(basename $src .c); for arm in $ARMS; do
  timeout -s KILL 120 ${RUN[$arm]} /tmp/$t >/tmp/st.out 2>/tmp/st.err; rc=$?
  ok=0; [ $rc = 0 ] && grep -qx PASS /tmp/st.out && ok=1
  echo "@@RUN $t $arm $ok rc=$rc"
  grep 'FAIL$' /tmp/st.out | sed "s/^/@@FAIL $t $arm /"
done; done; done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'PY'
import sys, collections
runs = collections.Counter(); bad = collections.Counter(); fails = collections.Counter(); ex = {}
for l in open(sys.argv[1]):
    p = l.split()
    if p[0] == '@@RUN':
        runs[p[1], p[2]] += 1
        if p[3] == '0': bad[p[1], p[2]] += 1
    elif p[0] == '@@FAIL':
        k = (p[1], p[2], p[3]); fails[k] += 1; ex.setdefault(k, ' '.join(p[3:]))
for k in sorted(runs): print(f'RESULT {k[0]} {k[1]}: {bad[k]} of {runs[k]} bad')
for k in sorted(fails): print(f'RESULT {k[0]} {k[1]} {k[2]}: failed {fails[k]} (e.g. {ex[k]})')
PY
