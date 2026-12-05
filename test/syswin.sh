#!/bin/sh
# syswin.sh SYSWIN ROUNDS [LAUNCHER...]: the app side of syswin under LAUNCHER (none: native), the sender natively.
sw=$1; rounds=$2; shift 2
shm=$(mktemp); dd if=/dev/zero of="$shm" bs=4096 count=1 2>/dev/null; trap 'rm -f "$shm"' EXIT
"$@" "$sw" app "$shm" nodefer &
app=$!
"$sw" send 0 "$shm" "$rounds"; s=$?
[ $s = 0 ] || kill $app 2>/dev/null
wait $app; a=$?
if [ $s = 0 ] && [ $a = 0 ]; then echo PASS; else echo "FAIL send=$s app=$a"; exit 1; fi
