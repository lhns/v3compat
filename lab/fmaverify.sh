#!/bin/bash
# fmaverify.sh: the FMA fast path against the helper, in the verify build (vec_call compares and exits 88), over the
# ctest's cases with 20 more random seeds, bench/fma, Java Bench and regstress's sites; hit counts per form.
cd "$(dirname "$0")/.." || exit 1
grep -m1 'model name' /proc/cpuinfo
export PATH="${JAVA_HOME_21_X64:-/usr/lib/jvm/default}/bin:$PATH"
RUN=$PWD/build/inst/bin/v3compat-run
: > /tmp/fmav.all
run() { # name cmd...
  local n=$1; shift
  "$@" >/tmp/o.$n 2>/tmp/e.$n; local rc=$?
  echo "RESULT verify $n rc=$rc $(tail -1 /tmp/o.$n | cut -c1-100)"
  [ $rc != 0 ] && head -c 400 /tmp/e.$n | head -4 | sed "s/^/RESULT STDERR $n /"
  grep -h '^FMAV ' /tmp/e.$n | sed "s/^/RESULT $n /"
  grep -h '^FMAV ' /tmp/e.$n >> /tmp/fmav.all
  grep -h FMAVERIFY /tmp/e.$n | head -3 | sed "s/^/RESULT MISMATCH $n /"
}
for s in 0 $(seq 1 20); do
  build/test/fma_inline gen /tmp/ref.$s $s >/dev/null || { echo "RESULT native gen failed"; continue; }
  run inline$s $RUN -- build/test/fma_inline check /tmp/ref.$s $s
done
run segv $RUN -- build/test/fma_inline segv
run benchfma $RUN -- /tmp/bench/fma 1
run regstress $RUN -- build/test/regstress 4 3 fmajit
run regblocks $RUN -- build/test/regstress 4 3 sig
run java $RUN -- java -XX:UseAVX=2 -cp /tmp/bench/classes Bench 8 1
echo "RESULT TOTAL (hits calls) by form:"
awk '/^FMAV/ {split($3,h,"="); split($4,c,"="); H[$2]+=h[2]; C[$2]+=c[2]} END {for (k in H) printf "RESULT total %s hits=%d calls=%d\n", k, H[k], C[k]}' /tmp/fmav.all | sort
