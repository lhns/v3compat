#!/bin/sh
# The kernel table for slotfree-suspend-v3: both probes, at RLIMIT_SIGPENDING=1000.
# Usage on a lab runner (7.0): sh run-table.sh <dir with probe.c and timer.c>
# Runs as a uid of its own so the per-user pending count starts at 0.
set -e
d=${1:-.}
gcc -O1 -pthread -o /tmp/stk-probe "$d/probe.c"
gcc -O1 -pthread -o /tmp/stk-timer "$d/timer.c"
uname -r
run() { if [ "$(id -u)" = 0 ]; then setpriv --reuid=23456 --regid=23456 --clear-groups prlimit --sigpending=1000:1000 "$1"; else prlimit --sigpending=1000:1000 "$1"; fi; }
run /tmp/stk-probe
run /tmp/stk-timer
