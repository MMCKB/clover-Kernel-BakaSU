#!/usr/bin/env bash
# One-shot build: pix106 sdm660 SouthWest-NG kernel + BakaSU + Droidspaces -> AnyKernel3 zip
set -euo pipefail

CI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KERNEL_DIR="${1:-${PWD}/kernel}"
OUT_DIR="${2:-${PWD}/build-out}"
ZIP_OUT="${3:-${PWD}/clover-SouthWest-NG-0.25.1-mmckb-BakaSU-dynamic-4.19.325-cip137.zip}"
BAKASU_REPO="${BAKASU_REPO:-https://github.com/Baka-SU/BakaSU.git}"

MAKE_ARGS=(
  O="${OUT_DIR}"
  ARCH=arm64
  CC=clang-14
  LD=ld.lld-14
  AR=llvm-ar-14
  NM=llvm-nm-14
  STRIP=llvm-strip-14
  OBJCOPY=llvm-objcopy-14
  OBJDUMP=llvm-objdump-14
  READELF=llvm-readelf-14
  LLVM=1
  LLVM_IAS=1
)

echo "==> [1/7] Integrating BakaSU (${BAKASU_REPO})"
cd "${KERNEL_DIR}"
if [ ! -d KernelSU/.git ]; then
  git clone --filter=blob:none --sparse "${BAKASU_REPO}" KernelSU
fi
(
  cd KernelSU
  if [ -n "${BAKASU_REF:-}" ]; then
    git checkout "${BAKASU_REF}"
  fi
  git sparse-checkout set kernel docs uapi
)
ln -sfn "$(realpath --relative-to=drivers KernelSU/kernel)" drivers/kernelsu
grep -q 'obj-$(CONFIG_KSU) += kernelsu/' drivers/Makefile || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> drivers/Makefile
grep -q 'source "drivers/kernelsu/Kconfig"' drivers/Kconfig || sed -i '/endmenu/i\source "drivers/kernelsu/Kconfig"' drivers/Kconfig
echo "    BakaSU commit: $(git -C KernelSU rev-parse --short HEAD)"

echo "==> [2/7] Applying Droidspaces cgroup patch"
patch -p1 --forward -r - < "${CI_DIR}/patches/02.fix_restore_cgroup_file_prefix_handling.patch" || {
  echo "    (patch already applied or skipped)"
}

echo "==> [2.5/7] Applying gt9xx ctp_vendor_info stack overflow fix"
patch -p1 --forward -r - < "${CI_DIR}/patches/03.fix_gt9xx_ctp_vendor_info_stack_overflow.patch" || {
  echo "    (patch already applied or skipped)"
}
grep -q 'char temp\[24\];' "${KERNEL_DIR}/drivers/input/touchscreen/gt9xx_zql6019/gt9xx.c" || {
  echo "ERROR: gt9xx ctp_vendor_info stack overflow fix not applied"; exit 1
}

echo "==> [2.6/7] Applying sched WALT try_to_wake_up uninit-cpu fix"
patch -p1 --forward -r - < "${CI_DIR}/patches/04.fix_sched_walt_try_to_wake_up_uninit_cpu.patch" || {
  echo "    (patch already applied or skipped)"
}
grep -q 'int cpu = task_cpu(p), success = 0;' "${KERNEL_DIR}/kernel/sched/core.c" || {
  echo "ERROR: sched WALT uninit-cpu fix not applied"; exit 1
}

echo "==> [3/7] Applying BakaSU Manual Hooks"
python3 "${CI_DIR}/scripts/apply_bakasu_hooks.py" "${KERNEL_DIR}"

echo "==> [4/7] Generating merged config"
mkdir -p "${OUT_DIR}"
make "${MAKE_ARGS[@]}" vendor/xiaomi/sdm660_defconfig >/dev/null
scripts/kconfig/merge_config.sh -O "${OUT_DIR}" \
  "${OUT_DIR}/.config" \
  arch/arm64/configs/vendor/xiaomi/clover.config \
  "${CI_DIR}/config/droidspaces.config" \
  "${CI_DIR}/config/bakasu.config" >/dev/null
make "${MAKE_ARGS[@]}" olddefconfig >/dev/null
# merge_config.sh does not unset the other members of a Kconfig `choice`.
# Explicitly select INIT_STACK_ALL_ZERO (matching pix106 official clang-22 build)
# so INIT_STACK_NONE cannot win when both end up =y.
if grep -q '^CONFIG_CC_HAS_AUTO_VAR_INIT_ZERO=y$' "${OUT_DIR}/.config"; then
  scripts/config --file "${OUT_DIR}/.config" \
    --disable INIT_STACK_NONE --disable INIT_STACK_ALL_PATTERN \
    --enable INIT_STACK_ALL_ZERO
  make "${MAKE_ARGS[@]}" olddefconfig >/dev/null
fi
echo "    clang: $(clang-14 --version | head -1)"
grep -E '^CONFIG_(CC_HAS_AUTO_VAR_INIT_ZERO|INIT_STACK_NONE|INIT_STACK_ALL_ZERO)=' "${OUT_DIR}/.config" || true

echo "==> [5/7] Building Image.gz-dtb"
make -j"$(nproc)" "${MAKE_ARGS[@]}" Image.gz-dtb

echo "==> [6/7] Verifying embedded config & symbols"
perl scripts/extract-ikconfig "${OUT_DIR}/arch/arm64/boot/Image" > "${OUT_DIR}/config-embedded-verified"
for sym in CONFIG_KSU=y CONFIG_KSU_MANUAL_HOOK=y CONFIG_KALLSYMS_ALL=y \
           CONFIG_MACH_XIAOMI_CLOVER=y \
           CONFIG_NAMESPACES=y CONFIG_CGROUPS=y CONFIG_SECCOMP=y CONFIG_OVERLAY_FS=y; do
  grep -q "^${sym}$" "${OUT_DIR}/config-embedded-verified" || { echo "MISSING ${sym}"; exit 1; }
done
# clover LineageOS 24 needs skip_initramfs to work (recovery-as-boot)
if grep -q "^CONFIG_INITRAMFS_IGNORE_SKIP_FLAG=y$" "${OUT_DIR}/config-embedded-verified"; then
  echo "ERROR: CONFIG_INITRAMFS_IGNORE_SKIP_FLAG must NOT be enabled on clover"; exit 1
fi
# INIT_STACK_ALL_ZERO is the official pix106 safety net; enforce it whenever the
# compiler supports auto-var-init=zero, else warn (patch 04 fixes the root cause anyway).
if grep -q "^CONFIG_CC_HAS_AUTO_VAR_INIT_ZERO=y$" "${OUT_DIR}/config-embedded-verified"; then
  if ! grep -q "^CONFIG_INIT_STACK_ALL_ZERO=y$" "${OUT_DIR}/config-embedded-verified"; then
    echo "ERROR: CONFIG_INIT_STACK_ALL_ZERO must be enabled when CC_HAS_AUTO_VAR_INIT_ZERO=y"; exit 1
  fi
else
  echo "    WARN: clang lacks auto-var-init=zero; INIT_STACK_ALL_ZERO unavailable (patch 04 still fixes WALT UB)"
fi
for sym in ksu_handle_execveat ksu_handle_faccessat ksu_handle_stat ksu_handle_sys_reboot; do
  grep -q " ${sym}$" "${OUT_DIR}/System.map" || { echo "MISSING symbol ${sym}"; exit 1; }
done
echo "    verification OK"

echo "==> [7/7] Packaging AnyKernel3 zip"
AK3="${OUT_DIR}/anykernel3"
rm -rf "${AK3}"
cp -a "${CI_DIR}/anykernel3" "${AK3}"
cp "${OUT_DIR}/arch/arm64/boot/Image.gz-dtb" "${AK3}/Image.gz-dtb"
chmod 755 "${AK3}/anykernel.sh" "${AK3}/tools/"*
chmod 644 "${AK3}/Image.gz-dtb"
( cd "${AK3}" && zip -r9 "${ZIP_OUT}" . -x "*.DS_Store" >/dev/null )
unzip -t "${ZIP_OUT}" >/dev/null
echo "    zip: ${ZIP_OUT}"
sha256sum "${ZIP_OUT}"
