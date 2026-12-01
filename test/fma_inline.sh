#!/bin/sh
# fma_inline.sh RUN PROG MODE: the scalar FMA forms (test/fma_inline.c) against silicon. MODE inline or helpers
# (V3COMPAT_HELPERS_ONLY=1): PROG records its results natively, then checks them under the client. MODE segv: a faulting
# memory source under the client, every register checked; MODE fpe: an unmasked exception from a signalling NaN, SIGFPE at the instruction with every register as before. Skips (77) without FMA unless V3COMPAT_CI=1.
run=$1; prog=$2; mode=$3
if ! grep -q ' fma' /proc/cpuinfo; then
    echo "no FMA on this CPU"
    [ "$V3COMPAT_CI" = 1 ] && exit 1
    exit 77
fi
case $mode in
segv|fpe) exec "$run" -- "$prog" "$mode" ;;
esac
ref=$(mktemp) || exit 1
trap 'rm -f "$ref"' EXIT
"$prog" gen "$ref" || exit 1
case $mode in
inline) "$run" -- "$prog" check "$ref" ;;
helpers) V3COMPAT_HELPERS_ONLY=1 "$run" -- "$prog" check "$ref" ;;
*) echo "mode?"; exit 2 ;;
esac
