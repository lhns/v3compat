#!/usr/bin/env python3
# rip.py PID DRDBG: three samples of the (single-threaded) process's pc, each with the mapping and, in DynamoRIO, the
# nearest function symbol of DRDBG. Attaches with gdb for each sample. Needs root.
import re, subprocess, sys, bisect, time
pid, dbg = sys.argv[1], sys.argv[2]
syms = []
if dbg != '-':
    for l in subprocess.run(['nm', '-C', dbg], capture_output=True, text=True).stdout.splitlines():
        p = l.split(None, 2)
        if len(p) == 3 and p[1] in 'tTwW': syms.append((int(p[0], 16), p[2]))
    syms.sort()
addrs = [a for a, _ in syms]
def where(pc):
    for l in open(f'/proc/{pid}/maps'):
        m = re.match(r'([0-9a-f]+)-([0-9a-f]+) \S+ ([0-9a-f]+) \S+ \S+\s*(.*)', l)
        b, e, off, f = int(m[1], 16), int(m[2], 16), int(m[3], 16), m[4].strip()
        if b <= pc < e:
            if f.endswith('libdynamorio.so') and syms:
                rel = pc - b + off
                i = bisect.bisect_right(addrs, rel) - 1
                return f'{f}+{rel:#x} {syms[i][1]}+{rel - syms[i][0]:#x}' if i >= 0 else f
            return f'{f or "anon"}+{pc - b + off:#x}'
    return 'unmapped'
for k in range(3):
    out = subprocess.run(['timeout', '20', 'gdb', '-q', '-batch', '-p', pid, '-ex', 'p/x $pc', '-ex', 'p/x $rsp'],
                         capture_output=True, text=True).stdout
    m = re.findall(r'= (0x[0-9a-f]+)', out)
    if not m: print('sample', k, 'no pc:', out[-200:].replace('\n', ' ')); continue
    pc = int(m[0], 16)
    print('sample', k, hex(pc), where(pc), 'sp', m[1] if len(m) > 1 else '?')
    time.sleep(0.5)
