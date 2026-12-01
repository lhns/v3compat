# Sourced: builds /tmp/NAME as this branch with fork commit PIN for each NAME of VERS other than fix (this branch's
# pin). Known names: base (fix-exit-default-action), mid (the fix with 1 ms parked sleeps), diag (base with a marker
# in the exit squelch).
declare -A PIN=([base]=3c68dcb9d9561135bc660d13f6e4ddccb6fd8908 [mid]=b9947afdd95a777c34f5c718f022ac67ec03d905
  [diag]=63c9e6768e5de0ee79f4d684620be68e208e1197)
VERS=${VERS:-base fix}
for v in $VERS base; do
  [ $v = fix ] && continue
  [ -x /tmp/$v/build/inst/bin/v3compat-run ] && continue
  git worktree add -q /tmp/$v HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT ${PIN[$v]})/" /tmp/$v/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/$v -B /tmp/$v/build >/dev/null && cmake --build /tmp/$v/build -j >/dev/null || { echo "$v build failed"; exit 1; }
done
srcdir() { [ $1 = fix ] && echo . || echo /tmp/$1; }
drdir() { echo $HOME/.cache/v3compat/dr-$(sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' $1/cmake/FetchDynamoRIO.cmake); }
