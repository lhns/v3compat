#!/usr/bin/env python3
# procdump.py PID: each thread's syscall, pc and the words on its stack that point into DynamoRIO, drmgr or the
# client, without stopping the process (gdb cannot attach to a group with a thread in vfork). Needs root.
# DR_DEBUG=<libdynamorio.so.debug> symbolizes an installed libdynamorio.so; syscall arguments that point into
# DynamoRIO's data (a futex word) are named from its symbol table.
import os, re, struct, subprocess, sys
pid = sys.argv[1]
segs = {}
def load_segs(lib):
    if lib not in segs:
        r = subprocess.run(['readelf', '-lW', lib], capture_output=True, text=True).stdout
        segs[lib] = [(int(m[1], 16), int(m[2], 16), int(m[3], 16))
                     for m in re.finditer(r'LOAD\s+(0x[0-9a-f]+)\s+(0x[0-9a-f]+)\s+\S+\s+(0x[0-9a-f]+)', r)]
    return segs[lib]
libs = []
for l in open(f'/proc/{pid}/maps'):
    m = re.match(r'([0-9a-f]+)-([0-9a-f]+) (\S+) (\S+) \S+ \S+\s*(.*)', l)
    if m and m[5].startswith('/') and ('x' in m[3] or 'dynamorio' in m[5]):
        libs.append((int(m[1], 16), int(m[2], 16), int(m[4], 16), m[5].strip(), 'x' in m[3]))
nms = {}
def nmsym(dbg, va):
    if dbg not in nms:
        out = subprocess.run(['nm', '-n', dbg], capture_output=True, text=True).stdout.splitlines()
        nms[dbg] = [(int(f[0], 16), f[2]) for f in (l.split() for l in out) if len(f) == 3]
    best = None
    for a, n in nms[dbg]:
        if a > va:
            break
        best = (a, n)
    return f'{best[1]}+{va - best[0]:#x}' if best else '?'
def sym(a, code=True):
    for b, e, off, lib, x in libs:
        if b <= a < e and (x or not code):
            fo = a - b + off
            va = next((fo - o + v for o, v, fs in load_segs(lib) if o <= fo < o + fs), fo)
            dbg = lib + '.debug' if os.path.exists(lib + '.debug') else lib
            if lib.endswith('/libdynamorio.so') and dbg == lib and os.environ.get('DR_DEBUG'):
                dbg = os.environ['DR_DEBUG']
            name = lib.split('/')[-1]
            if not x:
                return f'{name}+{va:#x} {nmsym(dbg, va)}'
            r = subprocess.run(['addr2line', '-f', '-i', '-e', dbg, hex(va)], capture_output=True,
                               text=True).stdout.splitlines()
            return f'{name}+{va:#x} ' + ' < '.join(r[k] + ' ' + r[k + 1].split('/')[-1] for k in range(0, len(r) - 1, 2))
    return None
mem = open(f'/proc/{pid}/mem', 'rb')
def ring():
    # Lab only (fork diag-vge-owner): the last takes and releases of thread_initexit_lock.
    dbg = os.environ.get('DR_DEBUG')
    dr = [x for x in libs if x[3].endswith('/libdynamorio.so')]
    if not dbg or not dr:
        return
    nmsym(dbg, 0)
    addr = {n: a for a, n in nms[dbg]}
    if 'vge_ring' not in addr:
        return
    def rt(va):
        lib = dr[0][3]
        for o, v, fs in load_segs(lib):
            if v <= va < v + fs:
                fo = va - v + o
                for b, e, off, _, _ in dr:
                    if off <= fo < off + (e - b):
                        return b + fo - off
        return None
    names = {1: 'locked', 2: 'trylock', 3: 'unlock', 4: 'handover', 5: 'takeover', 6: 'wait', 7: 'locked<'}
    try:
        mem.seek(rt(addr['vge_idx'])); idx = struct.unpack('<i', mem.read(4))[0]
        mem.seek(rt(addr['vge_ring'])); data = mem.read(128 * 24)
    except (OSError, TypeError) as e:
        print(f'ring: {e}'); return
    evs = sorted((e for e in struct.iter_unpack('<iiiiQ', data) if e[0] or e[3]), key=lambda e: e[0])
    print(f'== thread_initexit_lock ring, idx {idx}, last {min(len(evs), 60)}:')
    for seq, tid, p, op, pc in evs[-60:]:
        print(f'   {seq} tid {tid} pid {p} {names.get(op, op)} {sym(pc) or hex(pc)}')
ring()
for tid in sorted(subprocess.run(['ls', f'/proc/{pid}/task'], capture_output=True, text=True).stdout.split(), key=int):
    t = f'/proc/{pid}/task/{tid}'
    try:
        sc = open(f'{t}/syscall').read().split()
        print(f'== task {tid} state={open(f"{t}/stat").read().split(")")[1].split()[0]} wchan={open(f"{t}/wchan").read()} syscall={" ".join(sc)}')
    except OSError as e:
        print(f'== task {tid}: {e}'); continue
    if len(sc) < 3: continue
    sp, pc = int(sc[-2], 16), int(sc[-1], 16)
    print(f'   pc {sym(pc) or hex(pc)}')
    for a in sc[1:4]:
        s = sym(int(a, 16), False) if a.startswith('0x') else None
        if s: print(f'   arg {a} {s}')
    try:
        mem.seek(sp); data = mem.read(8 * 400)
    except OSError as e:
        print(f'   stack: {e}'); continue
    n = 0
    for (w,) in struct.iter_unpack('<Q', data):
        s = sym(w)
        if s and n < 30 and ('dynamorio' in s or 'drmgr' in s or 'v3compat' in s): print('   ' + s); n += 1
