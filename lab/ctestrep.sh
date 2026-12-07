#!/bin/bash
# ctestrep.sh N: the branch's ctest, each test repeated until it fails, up to N times, 300 s a test (log in lab-out). RESULT: failed tests.
cd "$(dirname "$0")/.." || exit 1
grep -m1 "model name" /proc/cpuinfo
mkdir -p lab-out
timeout -s KILL 240m ctest --test-dir build -j4 --timeout 300 --repeat until-fail:$1 --output-on-failure 2>&1 | tee lab-out/ctest.log >/tmp/ct.log; rc=${PIPESTATUS[0]}
tail -40 /tmp/ct.log
echo "RESULT ctest x$1 rc=$rc: $(grep -E '^[0-9]+% tests passed' /tmp/ct.log) failed: $(sed -n '/The following tests FAILED/,$p' /tmp/ct.log | grep -oE '[A-Za-z0-9_.-]+ \(' | tr -d '(' | tr '\n' ' ')"
