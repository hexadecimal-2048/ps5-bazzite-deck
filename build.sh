#!/bin/bash
# PS5 kernel RPM: Linux 7.3.7 + rmux's shitshow + patches/series, built with ps5-linux-image's builder
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCHES=$(cd "${PATCHES:-$SRC/patches}" && pwd)

REPO="${REPO:-$HOME/ps5-build-7.3}"
OLD="${OLD:-$HOME/ps5-linux-image}"
BUILDER_COMMIT=8a04f659159e794512a8f427f011b5b86fd9b5ed
PATCHES_BRANCH=shitshow
KERNEL_TAG=v7.3.7
KERNEL_COMMIT=c75c928bb4af01748aa107d9fb254e7ac79c49a9
RMUX_COMMIT=8de2aff32314686792fb69b05ff2ebf8c120f67e
MWIFIEX_COMMIT=6e87c85689a328e79885f31a69e41a1406f8c268
MWIFIEX_NXP_COMMIT=a5fe4e194bf99315e349d81d77d6dfacec70757a

[ -d "$REPO" ] && { echo "$REPO already exists. Remove it (rm -rf $REPO) or change REPO at the top of this script."; exit 1; }
command -v git >/dev/null || { echo "missing tool: git"; exit 1; }
[ "${PREPARE_ONLY:-0}" = 1 ] || command -v docker >/dev/null || { echo "missing tool: docker"; exit 1; }

echo "==> 1. builder ($BUILDER_COMMIT)"
git clone -q https://github.com/ps5-linux/ps5-linux-image "$REPO"
cd "$REPO"
git checkout -q "$BUILDER_COMMIT"
[ "${PREPARE_ONLY:-0}" != 1 ] && [ -d "$OLD/cache" ] && cp -r "$OLD/cache" cache && echo "    reusing download cache from $OLD/cache"

echo "==> 2. builder fixes"
# 2a. Wi-Fi driver: ps5-linux-mwifiex at a fixed commit; the builder applies its patches and sets ext_scan=2
B=docker/kernel-builder/build.sh
sed -i 's/MWIFIEX_REF:-main/MWIFIEX_REF:-'"$MWIFIEX_COMMIT"'/; s/^git -C "$PS5_MW" checkout "$MWIFIEX_REF" 2>\/dev\/null || true$/git -C "$PS5_MW" checkout -q "$MWIFIEX_REF"/' "$B"
grep -q "checkout -q \"\$MWIFIEX_REF\"" "$B" && grep -q "ps5-iw620-no-tdls.patch" "$B" && grep -q " ext_scan=2 " "$B" && ! grep -q "CONFIG_OBJTOOL=" "$B" || { echo "wifi driver edit failed"; exit 1; }

# Reproduce the exact NXP source used by the consolidated kernel, not a moving branch.
grep -Fxq 'git clone --depth 1 --branch "$MWIFIEX_NXP_REF" "$MWIFIEX_NXP_REPO" "$NXP_MW"' "$B" || { echo "NXP clone layout changed"; exit 1; }
sed -i '/^git clone --depth 1 --branch "\$MWIFIEX_NXP_REF" "\$MWIFIEX_NXP_REPO" "\$NXP_MW"$/c\
git init -q "$NXP_MW"\
git -C "$NXP_MW" fetch --depth 1 "$MWIFIEX_NXP_REPO" '"$MWIFIEX_NXP_COMMIT"'\
git -C "$NXP_MW" checkout -q --detach FETCH_HEAD\
test "$(git -C "$NXP_MW" rev-parse HEAD)" = '"$MWIFIEX_NXP_COMMIT" "$B"
grep -Fq "fetch --depth 1 \"\$MWIFIEX_NXP_REPO\" $MWIFIEX_NXP_COMMIT" "$B" || { echo "NXP pin edit failed"; exit 1; }
# 2c. pahole 1.31 instead of Debian trixie's 1.30, whose BTF Bazzite's LAVD scheduler (sched_ext) can't load
D=docker/kernel-builder/Dockerfile
sed -i 's/ dwarves / cmake git libdw-dev libelf-dev zlib1g-dev /' "$D"
cat >> "$D" << 'PAHOLE'
RUN git clone -q --depth 1 --branch v1.31 https://github.com/acmel/dwarves /tmp/dwarves \
 && cmake -S /tmp/dwarves -B /tmp/dwarves/build -DCMAKE_INSTALL_PREFIX=/usr -D__LIB=lib -DCMAKE_BUILD_TYPE=Release \
 && cmake --build /tmp/dwarves/build -j"$(nproc)" && cmake --install /tmp/dwarves/build && ldconfig && rm -rf /tmp/dwarves \
 && pahole --version | grep -qx v1.31
PAHOLE
grep -q "acmel/dwarves" "$D" && ! grep -q " dwarves " "$D" || { echo "pahole edit failed"; exit 1; }
# 2b. this repository's own driver patches (patches/mwifiex), after the builder's; they reach the container through
#     work/ps5-linux-patches, which the builder mounts at /ps5-linux-patches (copied there in step 3)
#     (each line lands right after the builder's last patch, so going through them in reverse keeps their order)
DP=("$PATCHES"/mwifiex/*.patch)
for ((i = ${#DP[@]} - 1; i >= 0; i--)); do
  p=${DP[i]}; [ -e "$p" ] || continue
  sed -i '/ps5-iw620-no-tdls.patch"$/a git -C "$NXP_MW" apply "/ps5-linux-patches/'"$(basename "$p")"'"' "$B"
  grep -q "/ps5-linux-patches/$(basename "$p")" "$B" || { echo "driver patch $(basename "$p") not wired in"; exit 1; }
done
grep -q -- '-v "$PATCHES_DIR":/ps5-linux-patches' build_image.sh || { echo "builder no longer mounts work/ps5-linux-patches"; exit 1; }
# 2c. video=DP-1:1920x1080@60 is rejected by the kernel on every connector probe ("User-defined mode not supported"); drop it
sed -i 's/ video=DP-1:1920x1080@60//' boot/cmdline.txt
grep -q 'video=' boot/cmdline.txt && { echo 'cmdline edit failed'; exit 1; }

echo "==> 3. kernel source: $KERNEL_TAG + $PATCHES_BRANCH patches"
mkdir -p work
# rmux's ps5-linux-patches-1 was removed from GitHub in November 2026: our mirror of his branch, up to the pinned commit
git clone -q -b "$PATCHES_BRANCH" https://github.com/VivaLaVent/ps5-linux-patches-rmux work/ps5-linux-patches
git -C work/ps5-linux-patches checkout -q "$RMUX_COMMIT"
for p in "$PATCHES"/mwifiex/*.patch; do [ ! -e "$p" ] || cp "$p" work/ps5-linux-patches/; done
# rmux's config with ours on top, every option set or added the same way (the builder's olddefconfig does the rest)
C=work/ps5-linux-patches/.config
cfg() { local o=${1%%=*}; o=${o#\# }; o=${o% is not set}; sed -i "/^$o=/d; /^# $o is not set$/d" "$C"; echo "$1" >> "$C"; }
cfg 'CONFIG_LOCALVERSION="-viva-oberon"'
cfg CONFIG_SUSPEND=y
cfg 'CONFIG_LSM="landlock,lockdown,yama,integrity,apparmor,bpf"'
cfg CONFIG_DEBUG_INFO_BTF=y
cfg CONFIG_USB_AUTOSUSPEND_DELAY=-1
cfg CONFIG_LOG_BUF_SHIFT=20
cfg CONFIG_MODULE_ALLOW_BTF_MISMATCH=y
cfg CONFIG_RTC_HCTOSYS=y                # the system time from the console's clock at boot (patches/ps5-rtc.patch)
cfg 'CONFIG_RTC_HCTOSYS_DEVICE="rtc0"'
cfg CONFIG_MT7921E=m
cfg '# CONFIG_PS5_GPUFREQ is not set'   # rmux's GPU clock driver: replaced by upstream's governor (drivers/ps5/gpufreq.c)
cfg CONFIG_NF_CONNTRACK_NETBIOS_NS=m    # firewalld's samba-client service
# Oberon readback and diagnostics. Retain the live RAPL-off default (unqualified).
cfg CONFIG_IKCONFIG=y
cfg CONFIG_IKCONFIG_PROC=y
cfg CONFIG_IOMMU_DEBUGFS=y
cfg CONFIG_AMD_IOMMU_DEBUGFS=y
cfg CONFIG_PERF_EVENTS_AMD_UNCORE=m
cfg '# CONFIG_PERF_EVENTS_INTEL_RAPL is not set'
for o in LOGITECH_FF LOGIRUMBLEPAD2_FF LOGIG940_FF LOGIWHEELS_FF; do cfg "CONFIG_$o=y"; done   # wheel force feedback
git clone -q --branch "$KERNEL_TAG" --depth 1 https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git work/linux73
[ "$(git -C work/linux73 rev-parse HEAD)" = "$KERNEL_COMMIT" ] || { echo "Unexpected kernel base"; exit 1; }
# rmux's patch without the two files Linux 7.3.6 changed under it: patches/ps5-rmux-7.3.6.patch carries his part of them
git -C work/linux73 apply --exclude=Makefile --exclude=drivers/bluetooth/btusb.c --exclude=drivers/gpu/drm/amd/amdgpu/vcn_v2_0.c ../ps5-linux-patches/linux.patch
grep -o '^[^# ]*\.patch' "$PATCHES/series" > work/series
while read -r p; do git -C work/linux73 apply "$PATCHES/$p"; done < work/series
# Optional initial baseline audit; not a constraint on subsequent development.
if [ "${VERIFY_OBERON_BASELINE:-0}" = 1 ]; then
  bash "$SRC/tools/verify-oberon-source.sh" work/linux73
fi
# committed and at an annotated tag, so the release is exactly <version>-viva-oberon (no "+" or "-dirty")
git -C work/linux73 add -A
git -C work/linux73 -c user.name=ps5-bazzite-deck -c user.email=ps5-bazzite-deck@users.noreply.github.com commit -qm "PS5 patches"
git -C work/linux73 -c user.name=ps5-bazzite-deck -c user.email=ps5-bazzite-deck@users.noreply.github.com tag -f -a "$KERNEL_TAG" -m "$KERNEL_TAG with PS5 patches"
cp work/ps5-linux-patches/.config work/linux73/.config
cp -r work/ps5-linux-patches work/linux73/ps5-linux-patches
grep -E '^CONFIG_LSM=|^CONFIG_DEBUG_INFO_BTF=|^CONFIG_MT7921E=|^CONFIG_MODULE_ALLOW_BTF_MISMATCH=|^CONFIG_NF_CONNTRACK_NETBIOS_NS=|^CONFIG_RTC_HCTOSYS=' work/linux73/.config

if [ "${PREPARE_ONLY:-0}" = 1 ]; then
  echo "Prepared source: $PWD/work/linux73"
  exit 0
fi

echo "==> 4. kernel package"
./build_image.sh --kernel-only --distro bazzite-deck --kernel "$PWD/work/linux73"
ls -l linux-bin/linux-ps5-*.rpm
