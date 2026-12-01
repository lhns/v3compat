# Sourced by the vfork labs: RUN[arm] for native, base (/tmp/base, origin/main's pin), fix (this branch's pin) and
# each NAME=COMMIT in $EXTRA (a fork commit, built here in /tmp/NAME). ARMS lists them in that order; DBG[arm] is the
# arm's libdynamorio.so.debug.
declare -A RUN DBG
pin() { sed -n 's/^set(V3COMPAT_DR_COMMIT \([0-9a-f]*\))/\1/p' $1/cmake/FetchDynamoRIO.cmake; }
dbg() { echo $HOME/.cache/v3compat/dr-$(pin $1)/lib64/release/libdynamorio.so.debug; }
RUN[native]=""; RUN[base]="/tmp/base/build/inst/bin/v3compat-run --"; RUN[fix]="$PWD/build/inst/bin/v3compat-run --"
DBG[native]=-; DBG[base]=$(dbg /tmp/base); DBG[fix]=$(dbg .)
ARMS="native base fix"
for e in $EXTRA; do
  n=${e%%=*}; c=${e#*=}
  git worktree add -q /tmp/$n HEAD && sed -i "s/^set(V3COMPAT_DR_COMMIT .*)/set(V3COMPAT_DR_COMMIT $c)/" /tmp/$n/cmake/FetchDynamoRIO.cmake
  cmake -S /tmp/$n -B /tmp/$n/build >/dev/null && cmake --build /tmp/$n/build -j >/dev/null || { echo "arm $n failed to build"; exit 1; }
  RUN[$n]="/tmp/$n/build/inst/bin/v3compat-run --"; DBG[$n]=$(dbg /tmp/$n); ARMS="$ARMS $n"
done
echo "arms: $ARMS"
