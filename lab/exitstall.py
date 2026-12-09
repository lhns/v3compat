#!/usr/bin/env python3
"""exitstall.py RUNS BT DRDEBUG: lab/exitstall.sh's runs and lab/exitstall.bt's trace -> RESULT lines.

Per arm: statuses, main's go -> exit_group histogram, and for the slow runs where main's time went (preempted,
blocked, on CPU), which DR locks it waited on and which DR functions it ran."""
import bisect, collections, re, subprocess, sys

runs_f, bt_f, dbg = sys.argv[1:4]

# DR symbols: link address -> name.
syms, names = [], []
try:
    for l in subprocess.run(['nm', '-n', '--defined-only', dbg], capture_output=True, text=True).stdout.splitlines():
        p = l.split()
        if len(p) >= 3:
            syms.append(int(p[0], 16)); names.append(p[2])
except OSError:
    pass
segs = []  # (vaddr, filesz, executable)
for l in subprocess.run(['readelf', '-lW', dbg], capture_output=True, text=True).stdout.splitlines():
    p = l.split()
    if p and p[0] == 'LOAD':
        segs.append((int(p[2], 16), int(p[5], 16), 'E' in ''.join(p[6:-1])))


def seg_base(span):
    """The link address start_code stands for: the executable segment's when end - start is its size."""
    for v, sz, x in segs:
        if x and abs(sz - span) < 0x2000:
            return v
    return segs[0][0] if segs else 0x71000000


def sym(off, base):
    if off == 1:
        return 'kernel'
    if off >= 0x3000000 or not syms:
        return 'other'
    a = off + base
    i = bisect.bisect_right(syms, a) - 1
    return names[i] if i >= 0 else hex(a)


runs = []
for l in open(runs_f):
    p = l.split()
    if not p or p[0] != '@@R':
        continue
    st = dict(kv.split('=', 1) for kv in p[7:] if '=' in kv)
    runs.append(dict(arm=p[1], i=int(p[2]), pid=int(p[3]), rc=int(p[4]), hang=p[5] == '1', out=p[6] == '1',
                     st={k: int(v) for k, v in st.items()}))

# Trace records, in order: each @@G opens one for its pid.
recs, cur = [], {}
for l in open(bt_f, errors='replace'):
    p = l.split()
    if not p or not p[0].startswith('@@') or len(p) < 3 or p[0] == '@@B':
        continue
    try:
        pid = int(p[1])
    except ValueError:
        continue
    if p[0] == '@@G':
        r = dict(pid=pid, t0=int(p[2]), base=seg_base(int(p[4], 16) - int(p[3], 16)), comm=p[5] if len(p) > 5 else '',
                 ev=[], end=None)
        recs.append(r); cur[pid] = r
        continue
    r = cur.get(pid)
    if r is None:
        continue
    r['ev'].append(p)
    if p[0] == '@@E':
        r['end'] = p

# Match runs to records in order (one @@G per run; check the pid).
ri = 0
for run in runs:
    run['rec'] = None
    j = ri
    while j < len(recs) and j < ri + 5 and recs[j]['pid'] != run['pid']:
        j += 1
    if j < len(recs) and recs[j]['pid'] == run['pid']:
        run['rec'] = recs[j]; ri = j + 1

BUCKETS = [0.1, 0.5, 1, 2, 5, 10, 20, 50, 1e9]


def bucket(ms):
    for b in BUCKETS:
        if ms < b:
            return b
    return BUCKETS[-1]


def summarize(r):
    """Main's window: total, preempted, blocked, on-CPU (ms), whether it reached exit_group, and details."""
    e = r['end']
    if e is None:
        return None
    tot, run_, blk = int(e[2]) / 1e6, int(e[3]) / 1e6, int(e[4]) / 1e6
    d = dict(tot=tot, run=run_, blk=blk, cpu=tot - run_ - blk, exited=e[8].startswith('exit'), nyield=int(e[6]),
             tyield=int(e[7]) / 1e6, nsw=int(e[5]), end=e[8])
    d['offs'] = [(int(p[2]) / 1e6, int(p[3]) / 1e6, int(p[4]), sym(int(p[5], 16), r['base'])) for p in r['ev'] if p[0] == '@@S']
    d['sc'] = [(int(p[2]) / 1e6, int(p[3]) / 1e6, int(p[4]), int(p[5])) for p in r['ev'] if p[0] == '@@C']
    d['futex'] = [(int(p[2]) / 1e6, sym(int(p[3], 16), r['base']), int(p[4])) for p in r['ev'] if p[0] == '@@F']
    d['stack'] = [sym(int(p[3], 16), r['base']) for p in r['ev'] if p[0] == '@@K']
    d['samples'] = collections.Counter(sym(int(p[3], 16), r['base']) for p in r['ev'] if p[0] == '@@P')
    d['abort'] = [int(p[2]) / 1e6 for p in r['ev'] if p[0] == '@@A' and p[5] == '6']
    d['sleep'] = [int(p[2]) / 1e6 for p in r['ev'] if p[0] == '@@N']
    d['sigs'] = [(int(p[2]) / 1e6, int(p[3])) for p in r['ev'] if p[0] == '@@D']
    w2 = [s for s in d['sc'] if s[2] == 1]
    d['stampw'] = w2[0][0] if w2 else None
    return d


arms = list(dict.fromkeys(r['arm'] for r in runs))
for a in arms:
    rs = [r for r in runs if r['arm'] == a]
    bad = collections.Counter(r['rc'] for r in rs if r['rc'] != 3)
    print(f"RESULT {a}: {len(rs)} runs, status != 3 in {sum(bad.values())} {dict(bad)}, hangs "
          f"{sum(r['hang'] for r in rs)}, children outliving {sum(r['out'] for r in rs)}, traced "
          f"{sum(1 for r in rs if r['rec'] and r['rec']['end'])}")
    ss = [(r, summarize(r['rec'])) for r in rs if r['rec']]
    ss = [(r, s) for r, s in ss if s]
    if not ss:
        continue
    h = collections.Counter((bucket(s['tot']), s['exited']) for _, s in ss)
    print(f"RESULT {a} go->exit_group ms (exited): " + ' '.join(
        f"<{b:g}:{h[b, True]}" for b in BUCKETS[:-1]) + f" >=50:{h[BUCKETS[-1], True]}; never reached exit_group: "
        + ' '.join(f"<{b:g}:{h[b, False]}" for b in BUCKETS if h[b, False]))
    tots = sorted(s['tot'] for _, s in ss if s['exited'])
    if tots:
        q = lambda f: tots[min(len(tots) - 1, int(f * len(tots)))]
        print(f"RESULT {a} go->exit_group: p50 {q(.5):.3f} p90 {q(.9):.3f} p99 {q(.99):.3f} p99.9 {q(.999):.3f} "
              f"max {tots[-1]:.3f} ms")
    for lo in (1, 5, 15):
        slow = [s for _, s in ss if s['tot'] >= lo]
        if not slow:
            continue
        T = sum(s['tot'] for s in slow)
        print(f"RESULT {a} >= {lo} ms: {len(slow)} runs, of their time preempted {sum(s['run'] for s in slow) / T:.0%}, "
              f"blocked {sum(s['blk'] for s in slow) / T:.0%}, on CPU {sum(s['cpu'] for s in slow) / T:.0%}; "
              f"sched_yield {sum(s['nyield'] for s in slow)} calls {sum(s['tyield'] for s in slow):.1f} ms; "
              f"stamp write by {sum(1 for s in slow if s['stampw'] is not None and s['stampw'] >= lo)} at >= {lo} ms")
        smp = collections.Counter()
        for s in slow:
            smp.update(s['samples'])
        print(f"RESULT {a} >= {lo} ms on-CPU samples: " + ', '.join(f"{k} {v}" for k, v in smp.most_common(12)))
        fx = collections.Counter(f[1] for s in slow for f in s['futex'])
        if fx:
            print(f"RESULT {a} >= {lo} ms futex on: " + ', '.join(f"{k} {v}" for k, v in fx.most_common(8)))
        bl = collections.Counter(o[3] for s in slow for o in s['offs'] if o[2] != 0)
        pr = collections.Counter(o[3] for s in slow for o in s['offs'] if o[2] == 0)
        print(f"RESULT {a} >= {lo} ms off-CPU > 0.2 ms at: blocked " + ', '.join(f"{k} {v}" for k, v in bl.most_common(6))
              + '; preempted ' + ', '.join(f"{k} {v}" for k, v in pr.most_common(6)))
    # The slowest runs and every wrong one, in detail.
    det = sorted(ss, key=lambda x: -x[1]['tot'])[:12] + [x for x in ss if x[0]['rc'] != 3]
    seen = set()
    for r, s in det:
        if id(r) in seen:
            continue
        seen.add(id(r))
        print(f"DETAIL {a} run {r['i']} pid {r['pid']} rc {r['rc']} {s['end']} tot {s['tot']:.2f} preempted {s['run']:.2f} "
              f"blocked {s['blk']:.2f} cpu {s['cpu']:.2f} switches {s['nsw']} yields {s['nyield']}/{s['tyield']:.2f}ms "
              f"stampwrite {s['stampw']} faulter-sleep {s['sleep'][:2]} abort {s['abort'][:2]} stamps {r['st']}")
        print(f"DETAIL   off: {[(round(o[0], 2), round(o[1], 2), o[2], o[3]) for o in s['offs']][:20]}")
        print(f"DETAIL   syscalls: {[(round(c[0], 2), round(c[1], 3), c[2], c[3]) for c in s['sc']][:30]}")
        print(f"DETAIL   futex: {[(round(f[0], 2), f[1], f[2]) for f in s['futex']][:20]} stack: {s['stack'][:40]}")
        print(f"DETAIL   samples: {s['samples'].most_common(15)} sigs: {s['sigs'][:10]}")
        if r['rc'] != 3:
            print(f"RESULT {a} wrong run {r['i']}: rc {r['rc']} {s['end']} main {s['tot']:.2f} ms (preempted "
                  f"{s['run']:.2f}, blocked {s['blk']:.2f}, cpu {s['cpu']:.2f}), abort at {s['abort'][:1]}, "
                  f"faulter slept at {s['sleep'][:1]}, top samples {s['samples'].most_common(4)}")
