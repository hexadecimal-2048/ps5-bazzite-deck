#!/bin/bash
# Kernel quality gate: what a change to kernel/ adds to the PS5 kernel, checked the way the kernel checks itself.
#   1. Assemble the kernel source as kernel/build.sh does, once at BASE and once from the working tree.
#   2. checkpatch --strict on the difference between the two trees: only lines this change adds are judged.
#   3. Build every object our patches touch with W=1: none may warn.
# Usage: kernel/scripts/check.sh [BASE] [WORKDIR]   (BASE: a git ref of this repository, default origin/main)
# LINUX_URL overrides where the stable kernel is cloned from (any mirror carrying the stable tags).
# Needs git, make, gcc, flex, bison, bc, libelf and libssl headers; about 3 GB and 5-10 minutes.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
BASE=${1:-origin/main}
W=${2:-$(mktemp -d)}
mkdir -p "$W"
B=$SRC/kernel/build.sh

# what build.sh pins and how it applies rmux's patch, read from build.sh itself so the two cannot drift
TAG=$(sed -n 's/^KERNEL_TAG=//p' "$B")
PIN=$(sed -n 's/^git -C work\/ps5-linux-patches checkout -q \([0-9a-f]*\).*/\1/p' "$B")
AMD=drivers/gpu/drm/amd
EXCLUDES=$(sed -n '/apply --exclude=/,/linux.patch$/p' "$B" | grep -o -- '--exclude=[^ \\]*' | sed "s|\$AMD|$AMD|")
[ -n "$TAG" ] && [ -n "$PIN" ] && [ -n "$EXCLUDES" ] || { echo "could not read the kernel pins from $B"; exit 1; }

echo "==> sources: Linux $TAG, rmux $PIN, base $BASE"
[ -d "$W/linux" ] || git clone -q --depth 1 --branch "$TAG" "${LINUX_URL:-https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git}" "$W/linux"
[ -d "$W/rmux" ] || git clone -q https://github.com/VivaLaVent/ps5-linux-patches-rmux "$W/rmux"
git -C "$W/rmux" checkout -q "$PIN"

# assemble <name> <patches dir>: Linux + rmux + series, committed so the two trees can be compared
assemble() {
  local t=$W/$1 p=$2
  rm -rf "$t"; git -C "$W/linux" worktree prune
  git -C "$W/linux" -c advice.detachedHead=false worktree add -q --detach "$t" "$TAG"
  # shellcheck disable=SC2086
  git -C "$t" apply $EXCLUDES "$W/rmux/linux.patch"
  for s in $(grep -o '^[^# ]*\.patch' "$p/series"); do
    git -C "$t" apply "$p/$s" || { echo "FAIL: $s does not apply ($1)"; return 1; }
  done
  git -C "$t" add -A
  git -C "$t" -c user.name=check -c user.email=check@localhost commit -qm "$1"
}
rm -rf "$W/base-patches"; mkdir -p "$W/base-patches"
git -C "$SRC" archive "$BASE" kernel/patches | tar -x -C "$W/base-patches" --strip-components=2
assemble base "$W/base-patches"
assemble head "$SRC/kernel/patches"
BT=$(git -C "$W/base" rev-parse HEAD); HT=$(git -C "$W/head" rev-parse HEAD)
fail=0

echo "==> checkpatch on what this change adds"
git -C "$W/head" diff "$BT" "$HT" > "$W/change.diff"
if [ ! -s "$W/change.diff" ]; then
  echo "no kernel source change"
else
  git -C "$W/head" diff --stat "$BT" "$HT" | tail -1
  # new files need no MAINTAINERS entry here; the series carries no commit messages to check
  if ! "$W/head/scripts/checkpatch.pl" --strict --no-tree --no-signoff --terse --show-types \
      --ignore FILE_PATH_CHANGES,COMMIT_MESSAGE,MISSING_SIGN_OFF "$W/change.diff" > "$W/checkpatch.txt"; then
    fail=1
  fi
  grep -E ': (ERROR|WARNING|CHECK):' "$W/checkpatch.txt" | head -50 || true
  tail -1 "$W/checkpatch.txt"
fi

echo "==> W=1 build of every object the PS5 patches touch"
cp "$W/rmux/.config" "$W/head/.config"
C=$W/head/.config
# build.sh's own config edits, then what only a compile check can do without (no BTF, no symbol versions)
eval "$(grep -E '^(cfg\(\)|cfg |for o in .*cfg )' "$B")"
cfg '# CONFIG_DEBUG_INFO_BTF is not set'
cfg '# CONFIG_MODVERSIONS is not set'
cfg '# CONFIG_GENDWARFKSYMS is not set'
make -s -C "$W/head" olddefconfig
# every .c our tree changes against plain Linux; amdgpu's own subdirectories (display, pm, amdkfd) only build as
# part of the amdgpu module, so that module is built whole and its warnings are kept to the files we change
CHANGED=$(git -C "$W/head" diff --name-only "$TAG" HEAD -- '*.c')
AMDGPU=drivers/gpu/drm/amd/amdgpu/
OBJS=$(echo "$CHANGED" | grep -v '^drivers/gpu/drm/amd/' |
       while read -r f; do d=$(dirname "$f"); grep -qsw "$(basename "${f%.c}").o" "$W/head/$d/Makefile" && echo "${f%.c}.o"; done)
echo "$(echo "$OBJS" | wc -w) objects, and the amdgpu module ($(echo "$CHANGED" | grep -c '^drivers/gpu/drm/amd/') files)"
# shellcheck disable=SC2086
if ! make -C "$W/head" -j"$(nproc)" -k W=1 $OBJS $AMDGPU > "$W/build.log" 2>&1; then
  grep -E ' error|Error [0-9]' "$W/build.log" | head -20; echo "FAIL: build errors"; fail=1
fi
echo "$CHANGED" | sed 's/[.]/\\./g; s/^/^/' > "$W/changed.re"
if grep -E 'warning:' "$W/build.log" | grep -Ef "$W/changed.re" > "$W/warnings.txt"; then
  head -40 "$W/warnings.txt"; echo "FAIL: $(wc -l < "$W/warnings.txt") W=1 warnings in files we change"; fail=1
else
  echo "no W=1 warnings in the files we change"
fi
exit $fail
