#!/bin/bash
# fsbase.sh: build /tmp/base, this tree pinned to the fork head without the flush-synch change (70686797b18616a3fadf7b40c37385b3efb6295b).
cd "$(dirname "$0")/.." || exit 1
[ -x /tmp/base/build/inst/bin/v3compat-run ] && exit 0
git worktree add -f /tmp/base HEAD >/dev/null 2>&1 || exit 1
sed -i -E "s/^set\(V3COMPAT_DR_COMMIT [0-9a-f]+\)/set(V3COMPAT_DR_COMMIT 70686797b18616a3fadf7b40c37385b3efb6295b)/" /tmp/base/cmake/FetchDynamoRIO.cmake
cmake -S /tmp/base -B /tmp/base/build >/dev/null && cmake --build /tmp/base/build -j >/dev/null
