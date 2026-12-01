#!/bin/bash
# ct50.sh: the new ctests, each repeated until it fails, 50 times at most, on this branch's pin. Per test: passed or
# the repeat it failed at, with its output.
grep -m1 "model name" /proc/cpuinfo
cd build
for t in vfork-sigign-ign-clone3-dyn vfork-sigign-handler-vfork-dyn vfork-group-end sig-ign ign-storm sig-eintr vfork-outside vfork-kill; do
  ctest -R "^$t\$" --repeat until-fail:50 --output-on-failure > /tmp/ct.out 2>&1; rc=$?
  if [ $rc = 0 ]; then echo "RESULT ctest $t: 50 of 50 passed"
  else echo "RESULT ctest $t: failed ($(grep -m1 -o 'Test #[0-9]*: [^ ]* .*' /tmp/ct.out | head -1))"; tail -40 /tmp/ct.out; fi
done
