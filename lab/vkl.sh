#!/bin/bash
# vkl.sh N: where vfork children SIGKILLed from another process die holding a DR lock. vfork_kill outside mode on the
# ledger arm (LEDGER, a fork commit printing "@@K init held exiting tid" for each child gone): per run, the status and
# the phase of the child whose death ended it (init 2: its locked thread init, 1: the client's and loader's init, 0: after
# its init, building blocks or in syscalls). Also the share of children that held anything, per phase.
grep -m1 "model name" /proc/cpuinfo
N=${1:-20}
EXTRA="ledger=$LEDGER" source lab/arms.sh
gcc -O2 -pthread test/vfork_kill.c -o /tmp/vk || exit 1
for i in $(seq $N); do for m in "300 random outside" "300 zero outside"; do
  timeout -s KILL 120 ${RUN[ledger]} /tmp/vk $m >/tmp/vk.out 2>/tmp/vk.err; rc=$?
  last=$(grep '^@@K' /tmp/vk.err | tail -1)
  echo "@@R ${m// /-} rc=$rc last: $last"
  grep '^@@K' /tmp/vk.err | sed "s/^/@@A ${m// /-} /"
done; done > lab-out/runs.txt
python3 - lab-out/runs.txt <<'PY'
import sys, re, collections
end = collections.Counter(); held = collections.Counter(); tot = collections.Counter()
for l in open(sys.argv[1]):
    m = re.match(r'@@R (\S+) rc=(\d+) last: @@K init=(\d+) held=(\d+) exiting=(\d+)', l)
    if m: end[m[1], m[2], 'init=' + m[3], 'held=' + m[4], 'exiting=' + m[5]] += 1
    m = re.match(r'@@A (\S+) @@K init=(\d+) held=(\d+) exiting=(\d+) tid=(\d+)', l)
    if m:
        base = 1 if m[2] == '2' else 0
        tot[m[1], m[2]] += 1
        if int(m[3]) > base: held[m[1], m[2]] += 1
for k, v in sorted(end.items()): print('RESULT run end', ' '.join(k), v)
for k, v in sorted(tot.items()): print(f'RESULT children {k[0]} init={k[1]}: {held[k]} of {v} held a lock')
PY
