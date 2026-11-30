# Sourced: builds /tmp/base as this branch with the base fork pin (fix-exit-default-action), not origin/main.
BASEPIN=3c68dcb9d9561135bc660d13f6e4ddccb6fd8908
if [ ! -x /tmp/base/build/inst/bin/v3compat-run ]; then
  git worktree add -q /tmp/base HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $BASEPIN)/" /tmp/base/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/base -B /tmp/base/build >/dev/null && cmake --build /tmp/base/build -j >/dev/null || { echo "base build failed"; exit 1; }
fi
