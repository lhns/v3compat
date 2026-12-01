#!/bin/bash
# vkl.sh N: where vfork children SIGKILLed from another process die holding a DR lock. vfork_kill outside mode on the
# ledger arm (LEDGER, a fork commit printing "@@K init held exiting tid" for each child gone, then "@@L init lock" for
# each lock it held): per run, the status and the phase of the child whose death ended it (init 2: its locked thread
# init, 1: the client's and loader's init, 0: after its init), and the locks such children held, by symbol.
grep -m1 "model name" /proc/cpuinfo
N=${1:-20}
EXTRA="ledger=$LEDGER" source lab/arms.sh
gcc -O2 -pthread test/vfork_kill.c -o /tmp/vk || exit 1
for i in $(seq $N); do for m in "300 random outside" "300 random outside syscalls" "300 random outside fresh" "300 random inside fresh"; do
  timeout -s KILL 120 ${RUN[ledger]} /tmp/vk $m >/tmp/vk.out 2>/tmp/vk.err; rc=$?
  last=$(grep '^@@K' /tmp/vk.err | tail -1)
  echo "@@R ${m// /-} rc=$rc last: $last"
  # The locks of the child whose death ended the run: the @@L lines after the last @@K.
  [ $rc = 89 ] && awk '/^@@K/ {n = NR} {l[NR] = $0} END {for (i = n + 1; i <= NR; i++) if (l[i] ~ /^@@L/) print "@@E " l[i]}' /tmp/vk.err
  grep '^@@K' /tmp/vk.err | sed "s/^/@@A ${m// /-} /"
done; done > lab-out/runs.txt
nm -C ${DBG[ledger]} > /tmp/nm.txt
python3 - lab-out/runs.txt /tmp/nm.txt <<'PY'
import sys, re, collections, bisect
syms = sorted((int(p[0], 16), p[2]) for p in (l.split() for l in open(sys.argv[2])) if len(p) == 3 and p[1] in 'bBdDsS')
addrs = [a for a, _ in syms]
def name(a):
    if a == 0: return 'not in DR data (heap)'
    i = bisect.bisect_right(addrs, a) - 1
    return f'{syms[i][1]}+{a - syms[i][0]:#x}' if i >= 0 else hex(a)
end = collections.Counter(); held = collections.Counter(); tot = collections.Counter(); locks = collections.Counter()
for l in open(sys.argv[1]):
    m = re.match(r'@@R (\S+) rc=(\d+) last: @@K init=(\d+) held=(\d+) exiting=(\d+)', l)
    if m: end[m[1], m[2], 'init=' + m[3], 'held=' + m[4], 'exiting=' + m[5]] += 1
    m = re.match(r'@@E @@L init=(\d+) lock=([0-9a-f]+)', l)
    if m: locks['init=' + m[1], name(int(m[2], 16))] += 1
    m = re.match(r'@@A (\S+) @@K init=(\d+) held=(\d+) exiting=(\d+) tid=(\d+)', l)
    if m:
        base = 1 if m[2] == '2' else 0
        tot[m[1], m[2]] += 1
        if int(m[3]) > base: held[m[1], m[2]] += 1
for k, v in sorted(end.items()): print('RESULT run end', ' '.join(k), v)
for k, v in sorted(tot.items()): print(f'RESULT children {k[0]} init={k[1]}: {held[k]} of {v} held a lock')
for k, v in sorted(locks.items(), key=lambda x: -x[1]): print(f'RESULT lock held at death {k[0]} {k[1]}: {v}')
PY
