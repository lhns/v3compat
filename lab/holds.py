#!/usr/bin/env python3
"""holds.py HOLDS DRDEBUG TSC_PER_NS ARMS: diag-holdtime's "@@H which tid cycles acquirer releaser" lines (prefixed
with the arm) -> per arm and lock: holds over the threshold, total and max, and the top acquirer/releaser pairs."""
import bisect, collections, subprocess, sys
holds_f, dbg, tsc, arms = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4].split()
syms, names = [], []
for l in subprocess.run(['nm', '-n', '--defined-only', dbg], capture_output=True, text=True).stdout.splitlines():
    p = l.split()
    if len(p) >= 3:
        syms.append(int(p[0], 16)); names.append(p[2])
base = 0x71000000
for l in subprocess.run(['readelf', '-lW', dbg], capture_output=True, text=True).stdout.splitlines():
    p = l.split()
    if p and p[0] == 'LOAD':
        base = int(p[2], 16); break
def sym(off):
    a = int(off, 16) + base
    i = bisect.bisect_right(syms, a) - 1
    return names[i] if i >= 0 else hex(a)
LOCK = ['dynamo_areas', 'heap_unit_lock', 'global_alloc_lock']
H = collections.defaultdict(list)
for l in open(holds_f, errors='replace'):
    p = l.split()
    if len(p) != 7 or p[1] != '@@H':
        continue
    H[p[0], int(p[2])].append((int(p[4]) / tsc / 1e6, sym(p[5]) + ' / ' + sym(p[6])))
print(f"RESULT holds over ~{1e6 / tsc / 1e6:.2f} ms (TSC {tsc:.2f}/ns)")
for a in arms:
    for w, name in enumerate(LOCK):
        x = H[a, w]
        if not x:
            continue
        ms = sorted(v for v, _ in x)
        tot = collections.Counter(); mx = collections.Counter(); n = collections.Counter()
        for v, k in x:
            tot[k] += v; n[k] += 1; mx[k] = max(mx[k], v)
        print(f"RESULT {a} {name}: {len(x)} holds, {sum(ms):.1f} ms in all, p99 {ms[int(.99 * (len(ms) - 1))]:.2f} max {ms[-1]:.2f} ms")
        for k, v in tot.most_common(5):
            print(f"RESULT {a} {name}   total {v:.1f} ms, {n[k]} holds, max {mx[k]:.2f}: {k}")
        for k, v in mx.most_common(3):
            print(f"RESULT {a} {name}   max {v:.2f} ms: {k}")
