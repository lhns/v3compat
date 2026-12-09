#!/usr/bin/env python3
"""exitstall.py RUNS BT DRDEBUG: lab/exitstall.sh's runs and lab/exitstall.bt's trace -> RESULT lines.

The race: the faulter starts its TE_POSTMS sleep once it sees go; main must reach its exit_group first. Per arm:
statuses, and main's lag = its exit stamp's write less the faulter's sleep start (natively below 0). For the
runs with the longest lag, where main's time went within that interval: preempted, blocked (each futex or mprotect
with the DR functions on its stack), on CPU (samples)."""
import bisect, collections, subprocess, sys

runs_f, bt_f, dbg = sys.argv[1:4]

syms, names = [], []
try:
    for l in subprocess.run(['nm', '-n', '--defined-only', dbg], capture_output=True, text=True).stdout.splitlines():
        p = l.split()
        if len(p) >= 3:
            syms.append(int(p[0], 16)); names.append(p[2])
except OSError:
    pass
segs = []
try:
    for l in subprocess.run(['readelf', '-lW', dbg], capture_output=True, text=True).stdout.splitlines():
        p = l.split()
        if p and p[0] == 'LOAD':
            segs.append((int(p[2], 16), int(p[5], 16), 'E' in ''.join(p[6:-1])))
except OSError:
    pass


def seg_base(span):
    for v, sz, x in segs:
        if x and abs(sz - span) < 0x2000:
            return v
    return segs[0][0] if segs else 0x71000000


def sym(off, base):
    if off == 1:
        return 'kernel'
    if off >= 0x3000000 or not syms:
        return 'other'
    i = bisect.bisect_right(syms, off + base) - 1
    return names[i] if i >= 0 else hex(off + base)


runs = []
for l in open(runs_f):
    p = l.split()
    if p and p[0] == '@@R':
        st = dict(kv.split('=', 1) for kv in p[7:] if '=' in kv)
        runs.append(dict(arm=p[1], i=int(p[2]), pid=int(p[3]), rc=int(p[4]), hang=p[5] == '1', out=p[6] == '1',
                         st={k: int(v) for k, v in st.items()}))

recs = collections.defaultdict(list)
cur = {}
for l in open(bt_f, errors='replace'):
    p = l.split()
    if len(p) < 3 or not p[0].startswith('@@') or p[0] == '@@B':
        continue
    try:
        pid = int(p[1])
    except ValueError:
        continue
    if p[0] == '@@G':
        r = dict(base=seg_base(int(p[4], 16) - int(p[3], 16)), ev=[], end=None)
        recs[pid].append(r); cur[pid] = r
    elif pid in cur:
        cur[pid]['ev'].append(p)
        if p[0] == '@@E':
            cur[pid]['end'] = p

for run in runs:
    run['rec'] = recs[run['pid']].pop(0) if recs[run['pid']] else None


def analyze(r):
    ev, b = r['ev'], r['base']
    ms = lambda x: int(x) / 1e6
    writes = [ms(p[2]) for p in ev if p[0] == '@@C' and p[4] == '1']
    sleep = [ms(p[2]) for p in ev if p[0] == '@@N']
    d = dict(sw=writes[1] if len(writes) > 1 else None, n=sleep[0] if sleep else None,
             end=r['end'][8] if r['end'] else 'untraced', tot=ms(r['end'][2]) if r['end'] else None)
    d['lag'] = d['sw'] - d['n'] if d['sw'] is not None and d['n'] is not None else None
    # Waits with their stacks: each F/M line, then its K lines.
    waits, last = [], None
    for p in ev:
        if p[0] in ('@@F', '@@M'):
            last = dict(t=ms(p[2]), what=('futex ' if p[0] == '@@F' else 'mprotect ') + sym(int(p[3], 16), b), stack=[])
            waits.append(last)
        elif p[0] == '@@K' and last is not None:
            s = sym(int(p[3], 16), b)
            if s not in ('other', 'kernel') and (not last['stack'] or last['stack'][-1] != s):
                last['stack'].append(s)
    d['waits'] = waits
    d['sc'] = [(ms(p[2]), ms(p[3]), int(p[4])) for p in ev if p[0] == '@@C']
    d['offs'] = [(ms(p[2]), ms(p[3]), int(p[4])) for p in ev if p[0] == '@@S']
    d['samples'] = [(ms(p[2]), sym(int(p[3], 16), b)) for p in ev if p[0] == '@@P']
    d['sigs'] = [(ms(p[2]), int(p[3])) for p in ev if p[0] == '@@D']
    return d


def within(d, lo, hi):
    """Main's time in [lo, hi): preempted, blocked (by the syscall it was in), and on CPU."""
    pre = blk = 0.0
    by = collections.Counter()
    for t, dur, st in d['offs']:
        o = max(0.0, min(hi, t + dur) - max(lo, t))
        if o <= 0:
            continue
        if st == 0:
            pre += o
        else:
            blk += o
            sc = [c for c in d['sc'] if c[0] <= t + 0.001 and c[0] + c[1] >= t]
            nr = sc[-1][2] if sc else -1
            what = {202: 'futex', 35: 'nanosleep', 10: 'mprotect', 1: 'write', 24: 'sched_yield'}.get(nr, f'nr{nr}')
            if nr == 202:
                w = [x for x in d['waits'] if x['what'].startswith('futex') and x['t'] <= t + 0.001]
                if w:
                    what += ' ' + w[-1]['what'].split(' ', 1)[1] + ' <- ' + ' < '.join(w[-1]['stack'][:6])
            by[what] += o
    return pre, blk, max(0.0, (hi - lo) - pre - blk), by


B = [-1, 0, 0.5, 1, 2, 5, 10, 15, 20, 1e9]
for a in dict.fromkeys(r['arm'] for r in runs):
    rs = [r for r in runs if r['arm'] == a]
    bad = collections.Counter(r['rc'] for r in rs if r['rc'] != 3)
    an = [(r, analyze(r['rec'])) for r in rs if r['rec']]
    print(f"RESULT {a}: {len(rs)} runs, status != 3 in {sum(bad.values())} {dict(bad)}, hangs {sum(r['hang'] for r in rs)}, "
          f"children outliving {sum(r['out'] for r in rs)}, traced {len(an)}")
    h = collections.Counter()
    for _, d in an:
        if d['lag'] is None:
            h['no stamp write' if d['n'] is not None else 'no faulter sleep'] += 1
        else:
            h[next(b for b in B if d['lag'] < b)] += 1
    print(f"RESULT {a} main's lag (exit stamp write - faulter sleep start, ms): "
          + ' '.join(f"<{b:g}:{h[b]}" for b in B if h[b]) + ' ' + ' '.join(f"{k}:{v}" for k, v in h.items() if isinstance(k, str)))
    tail = sorted([x for x in an if x[1]['lag'] is not None and x[1]['lag'] >= 1], key=lambda x: -x[1]['lag'])
    if tail:
        P = Bk = C = 0.0
        by = collections.Counter()
        for _, d in tail:
            p_, b_, c_, w_ = within(d, d['n'], d['sw'])
            P += p_; Bk += b_; C += c_; by.update(w_)
        T = P + Bk + C
        print(f"RESULT {a} lag >= 1 ms: {len(tail)} runs, {T:.1f} ms in all: preempted {P / T:.0%}, blocked {Bk / T:.0%}, "
              f"on CPU {C / T:.0%}")
        for k, v in by.most_common(8):
            print(f"RESULT {a}   blocked {v:.1f} ms in {k}")
        smp = collections.Counter(s for _, d in tail for t, s in d['samples'] if d['n'] <= t < d['sw'])
        print(f"RESULT {a}   on-CPU samples: " + ', '.join(f"{k} {v}" for k, v in smp.most_common(10)))
    for r, d in tail[:8] + [x for x in an if x[0]['rc'] != 3 or x[1]['lag'] is None]:
        lo = d['n'] if d['n'] is not None else 0
        hi = d['sw'] if d['sw'] is not None else (d['tot'] or lo)
        p_, b_, c_, w_ = within(d, lo, hi)
        print(f"DETAIL {a} run {r['i']} rc {r['rc']} {d['end']} lag {d['lag']} (faulter sleep {d['n']}, stamp write "
              f"{d['sw']}): preempted {p_:.2f} blocked {b_:.2f} cpu {c_:.2f} {dict(w_)}")
        print(f"DETAIL   offs {[(round(t, 2), round(u, 2), s) for t, u, s in d['offs'] if t + u >= lo and t <= hi][:15]}")
        print(f"DETAIL   syscalls {[(round(t, 2), round(u, 3), n) for t, u, n in d['sc'] if t + u >= lo and t <= hi][:25]}")
        for w in d['waits']:
            if lo - 0.5 <= w['t'] <= hi:
                print(f"DETAIL   {round(w['t'], 2)} {w['what']} <- {' < '.join(w['stack'][:10])}")
        print(f"DETAIL   samples {[(round(t, 2), s) for t, s in d['samples'] if lo <= t <= hi][:20]} sigs {d['sigs'][:8]}")
        if r['rc'] != 3:
            print(f"RESULT {a} wrong run {r['i']}: rc {r['rc']} {d['end']} lag {d['lag']}: preempted {p_:.2f} "
                  f"blocked {b_:.2f} {dict(w_)} cpu {c_:.2f}")
