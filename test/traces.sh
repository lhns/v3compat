#!/bin/sh
# traces.sh RUN PROG ARGS...: V3COMPAT_DR_OPTS=-enable_traces really turns DynamoRIO's traces on, and they are off
# without it. The stat is DR's release stat "Trace fragments generated" (core/lib/statsx.h, num_traces); the
# -rstats_to_stderr dump leaves out zero stats, so off means the line is absent.
RUN=$1; shift
stat() { sed -n 's/^ *Trace fragments generated *: *\([0-9][0-9]*\)$/\1/p'; }
off=$(V3COMPAT_DR_OPTS="-rstats_to_stderr" "$RUN" -- "$@" 2>&1 >/dev/null) || { echo "run failed (off)"; echo "$off"; exit 1; }
echo "$off" | grep -q 'statistics:' || { echo "no stats dump without -enable_traces"; echo "$off"; exit 1; }
n_off=$(echo "$off" | stat); n_off=${n_off:-0}
on=$(V3COMPAT_DR_OPTS="-enable_traces -rstats_to_stderr" "$RUN" -- "$@" 2>&1 >/dev/null) || { echo "run failed (on)"; echo "$on"; exit 1; }
n_on=$(echo "$on" | stat); n_on=${n_on:-0}
echo "trace fragments generated: default $n_off, -enable_traces $n_on"
[ "$n_off" = 0 ] || { echo "traces are on by default"; exit 1; }
[ "$n_on" -gt 0 ] || { echo "-enable_traces made no traces"; echo "$on"; exit 1; }
