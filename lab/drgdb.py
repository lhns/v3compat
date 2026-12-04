#!/usr/bin/env python3
# drgdb.py PID DEBUGFILE: attaches gdb to a hung process under DynamoRIO, loads the symbols of DEBUGFILE (the build's
# libdynamorio.so.debug) at the library's load address, and dumps every DynamoRIO thread's signal state with the
# LAB-ONLY registry of the fork's lab-kh-diag branch (lab_info, lab_dc, lab_tid). Needs root.
import os, re, subprocess, sys, tempfile
pid, dbg = sys.argv[1], sys.argv[2]
base = None
for l in open(f'/proc/{pid}/maps'):
    m = re.match(r'([0-9a-f]+)-[0-9a-f]+ \S+ ([0-9a-f]+) \S+ \S+\s+(\S*libdynamorio\.so\S*)', l)
    if m and int(m[2], 16) == 0:
        base = int(m[1], 16); break
print('load base', hex(base) if base else None, 'debug file', dbg, os.path.exists(dbg))
secs = []
for l in subprocess.run(['readelf', '-SW', dbg], capture_output=True, text=True).stdout.split('\n'):
    m = re.match(r'\s*\[\s*\d+\]\s+(\S+)\s+(\S+)\s+([0-9a-f]+)\s+[0-9a-f]+\s+[0-9a-f]+\s+\S+\s+(\S*)', l)
    if m and 'A' in m[4] and m[1] != '.text':
        secs.append((m[1], int(m[3], 16)))
text = next(int(re.match(r'\s*\[\s*\d+\]\s+\.text\s+\S+\s+([0-9a-f]+)', l)[1], 16)
            for l in subprocess.run(['readelf', '-SW', dbg], capture_output=True, text=True).stdout.split('\n')
            if re.match(r'\s*\[\s*\d+\]\s+\.text\s', l))
cmd = f'add-symbol-file {dbg} {base + text:#x} ' + ' '.join(f'-s {n} {base + a:#x}' for n, a in secs if a) + '\n'
dump = r'''
import gdb, os
def ev(e):
    try: return gdb.parse_and_eval(e)
    except Exception as x: return 'ERR(%s)' % x
def sets(name, e):
    try:
        v = gdb.parse_and_eval(e)
        return name + '=' + ','.join('%x' % int(v['sig'][i]) for i in range(int(v['sig'].type.sizeof // 8)))
    except Exception as x: return name + '=ERR(%s)' % x
pid = %PID%
n = int(ev('lab_n'))
print('lab_n', n, 'enter48', ev('lab_enter[48]'), 'enter(all nonzero)', [(i, int(ev('lab_enter[%d]' % i))) for i in range(65) if int(ev('lab_enter[%d]' % i))])
for i in range(min(n, 256)):
    tid = int(ev('lab_tid[%d]' % i))
    alive = os.path.exists('/proc/%d/task/%d' % (pid, tid))
    print('=== thread slot', i, 'tid', tid, 'alive', alive)
    if not alive: continue
    dc = '((dcontext_t*)lab_dc[%d])' % i
    info = '((thread_sig_info_t*)lab_info[%d])' % i
    for what in ('signals_pending', 'whereami', 'is_exiting'):
        print('  ', what, ev(dc + '->' + what))
    for what in ('accessing_sigpending', 'nested_pending_ok', 'num_pending', 'interrupted', 'interrupted_pc', 'multiple_pending_units'):
        print('  ', what, ev(info + '->' + what))
    for s in ('receive_blocked', 'overflow_blocked', 'app_sigblocked', 'kernel_held'):
        print('  ', sets(s, info + '->' + s))
    print('   at_syscall', ev(dc + '->upcontext.upcontext.at_syscall'), 'eintr_by_us', ev('((os_thread_data_t*)' + dc + '->os_field)->syscall_eintr_by_us'), 'processing_signal', ev('((os_thread_data_t*)' + dc + '->os_field)->processing_signal'), 'xip', ev(dc + '->upcontext.upcontext.mcontext.xip'), 'next_tag', ev(dc + '->next_tag'), 'asynch_target', ev(dc + '->asynch_target'))
    for sig in (48,):
        p = info + '->sigpending[%d]' % sig
        if int(ev(p)) != 0:
            print('   pending[48]: rip', ev('((sigpending_t*)%s)->rt_frame.uc.uc_mcontext.rip' % p), 'use_sigcontext', ev('((sigpending_t*)%s)->use_sigcontext' % p), 'unblocked_at_receipt', ev('((sigpending_t*)%s)->unblocked_at_receipt' % p), 'si_code', ev('((sigpending_t*)%s)->rt_frame.info.si_code' % p), 'rax', ev('((sigpending_t*)%s)->rt_frame.uc.uc_mcontext.rax' % p))
    print('   last_fragment', ev(dc + '->last_fragment'))
    print('   *last_fragment', ev('*' + dc + '->last_fragment'))
    print('   *last_exit', ev('*' + dc + '->last_exit'))
    for sig in range(1, 65):
        kinds = ('recv', 'drop_nested', 'drop_ign', 'rec', 'deliv', 'reroute', 'trans_requeue', 'trans_drop', 'ignored_dup')
        c = {k: int(ev('lab_cnt[%d][%d][%d]' % (i, j, sig))) for j, k in enumerate(kinds)}
        p = ev(info + '->sigpending[%d]' % sig)
        pl = 0
        try:
            q = p
            while int(q) != 0 and pl < 2000:
                pl += 1; q = ev('((sigpending_t*)%d)->next' % int(q))
        except Exception: pl = -1
        if any(c.values()) or pl:
            print('   sig', sig, 'pending-list-len', pl, c)
print('=== backtraces')
gdb.execute('info threads')
gdb.execute('thread apply all bt 14')
'''.replace('%PID%', pid)
with tempfile.NamedTemporaryFile('w', suffix='.py', delete=False) as f: f.write(dump)
with tempfile.NamedTemporaryFile('w', suffix='.gdb', delete=False) as g:
    g.write('set pagination off\nset confirm off\nset auto-load safe-path /\n' + cmd + f'source {f.name}\n')
r = subprocess.run(['gdb', '-q', '-batch', '-p', pid, '-x', g.name], capture_output=True, text=True, timeout=100)
print(r.stdout[-30000:]); print(r.stderr[-3000:])
