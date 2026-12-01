# Sourced: builds /tmp/NAME as this branch with fork commit PIN for each NAME of VERS other than fix (this branch's
# pin). Known names: base (rebase-master-20261110 with fix-exit-default-action), diag (base with a marker
# in the exit squelch).
declare -A PIN=([base]=2d2b4bf3ce8498fdbe1c95b3d5598e01ebf55618
  [diag]=ed1e6f89cf168c15ce4bbcb08a061e648420ebd7)
VERS=${VERS:-base fix}
for v in $VERS base; do
  [ $v = fix ] && continue
  [ -x /tmp/$v/build/inst/bin/v3compat-run ] && continue
  git worktree add -q /tmp/$v HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT ${PIN[$v]})/" /tmp/$v/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/$v -B /tmp/$v/build >/dev/null && cmake --build /tmp/$v/build -j >/dev/null || { echo "$v build failed"; exit 1; }
done
srcdir() { [ $1 = fix ] && echo . || echo /tmp/$1; }
drdir() { echo $HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' $1/cmake/FetchDynamoRIO.cmake); }
