#!/usr/bin/env python3
"""vgestuck.py N "ARMS": a parent stuck in its end. Each fatal case of test/group_end (pre segv, pre abrt) dumps core
through a pipe whose reader waits STUCK s (VGE_STUCK, default 20) before it reads, so the faulting group stays in its
end that long while its vfork child runs on. Natively the child exits after its own 20 ms; under v3compat a child
waiting on a lock its parent's group kept must take it over after 5 s, not wait for the dump. Per run: status, how long
after the fault a child of the process was last seen, and whether any group_end outlived the process by 2 s."""
import os, subprocess, sys, time
N = int(sys.argv[1]); ARMS = sys.argv[2].split()
print(next(l for l in open("/proc/cpuinfo") if l.startswith("model name")).strip(), flush=True)
STUCK = int(os.environ.get("VGE_STUCK", "20"))
helper = "/usr/local/bin/vgecore"
subprocess.run(["sudo", "tee", helper], input=f"#!/bin/sh\nsleep {STUCK}\ncat >/dev/null\n".encode(), stdout=subprocess.DEVNULL, check=True)
subprocess.run(["sudo", "chmod", "755", helper], check=True)
subprocess.run(["sudo", "sysctl", "-q", f"kernel.core_pattern=|{helper}"], check=True)
os.makedirs("lab-out", exist_ok=True)

def procs(live=False):
    """group_end pid -> ppid; with live, zombies (an exited child its parent does not reap while it dumps) left out."""
    out = {}
    for p in os.listdir("/proc"):
        if not p.isdigit(): continue
        try:
            s = open(f"/proc/{p}/stat").read()
        except OSError:
            continue
        comm = s[s.index("(") + 1:s.rindex(")")]
        f = s[s.rindex(")") + 2:].split()
        if comm == "group_end" and (live is False or f[0] not in "ZX"):
            out[int(p)] = int(f[1])
    return out

stats = {}
for i in range(N):
    for arm in ARMS:
        pre, T = {"base": ("/tmp/base/build/inst/bin/v3compat-run", "/tmp/base/build/test/group_end"),
                  "fix": ("build/inst/bin/v3compat-run", "build/test/group_end"),
                  "native": (None, "build/test/group_end")}[arm]
        for kind, want in (("segv", 139), ("abrt", 134)):
            cmd = ([pre, "--"] if pre else []) + [T, "64", "300", "pre", kind, "vfork"]
            env = dict(os.environ, TE_STAMP="1", TE_POSTMS="20")
            err = open("lab-out/e.txt", "w+")
            p = subprocess.Popen(["bash", "-c", "ulimit -c unlimited; exec \"$@\"", "x"] + cmd, env=env,
                                 stdout=subprocess.DEVNULL, stderr=err)
            last_child = None; t0 = time.monotonic()
            while p.poll() is None and time.monotonic() - t0 < STUCK + 60:
                ps = procs()
                kids = procs(True)
                if any(pp in ps for pp in kids.values()):
                    last_child = time.monotonic()
                time.sleep(0.02)
            hang = p.poll() is None
            if hang:
                subprocess.run(["pkill", "-9", "-x", "group_end"]); p.kill()
            rc = p.wait(); end = time.monotonic()
            outlived = False
            while procs() and time.monotonic() - end < 2: time.sleep(0.1)
            if procs():
                outlived = True; subprocess.run(["pkill", "-9", "-x", "group_end"])
            err.seek(0); fault = None
            for l in err:
                if l.startswith("@@T fault "): fault = int(l.split()[2]) / 1e9
            child = None if last_child is None or fault is None else last_child - fault
            dur = None if fault is None else end - fault
            rcs = rc if rc >= 0 else 128 - rc
            k = f"{arm}.{kind}"
            st = stats.setdefault(k, {"n": 0, "bad": 0, "child": []})
            st["n"] += 1
            bad = hang or outlived or rcs != want
            st["bad"] += bad
            if child is not None: st["child"].append(child)
            print(f"{k} round {i}: rc={rcs} want {want} end={dur and round(dur, 2)} s live_child_last={child and round(child, 3)} s"
                  f"{' HANG' if hang else ''}{' OUTLIVED' if outlived else ''}", flush=True)
for k, st in sorted(stats.items()):
    c = st["child"]
    print(f"RESULT vgestuck-{k}: {st['bad']} bad of {st['n']}; live child last seen after the fault: "
          f"max {max(c):.3f} s, min {min(c):.3f} s" if c else f"RESULT vgestuck-{k}: {st['bad']} bad of {st['n']}; no child seen", flush=True)
