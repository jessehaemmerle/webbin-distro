#!/usr/bin/env bash
# Boot the built Aptura ISO in QEMU/KVM for manual testing.
#   ./scripts/test-vm.sh [path-to.iso]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"
load_distro_env

ISO="${1:-${REPO_ROOT}/${DIST_DIR}/${ISO_NAME}}"
[ -f "${ISO}" ] || die "ISO not found: ${ISO} (build it first with ./build.sh)"
require_cmd qemu-system-x86_64

# -cpu host requires KVM; fall back to a portable vCPU under TCG emulation.
ACCEL="tcg" CPU="max"
if [ -e /dev/kvm ]; then ACCEL="kvm" CPU="host"; fi
log "Booting ${ISO} in QEMU (accel=${ACCEL}, cpu=${CPU})"

# Throwaway disk so Calamares install tests don't touch the host.
DISK="${REPO_ROOT}/build/test-disk.qcow2"
if [ ! -f "${DISK}" ]; then
  mkdir -p "$(dirname "${DISK}")"
  qemu-img create -f qcow2 "${DISK}" 25G >/dev/null
fi

# UEFI firmware: prefer split CODE/VARS images (with a writable per-VM copy of
# the VARS), fall back to a combined OVMF.fd, else boot legacy BIOS.
FIRMWARE_ARGS=()
for code in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd; do
  vars="${code%CODE*}VARS${code##*CODE}"
  if [ -f "${code}" ] && [ -f "${vars}" ]; then
    VARS_COPY="${REPO_ROOT}/build/test-ovmf-vars.fd"
    [ -f "${VARS_COPY}" ] || cp "${vars}" "${VARS_COPY}"
    FIRMWARE_ARGS=(
      -drive "if=pflash,format=raw,readonly=on,file=${code}"
      -drive "if=pflash,format=raw,file=${VARS_COPY}"
    )
    break
  fi
done
if [ "${#FIRMWARE_ARGS[@]}" -eq 0 ]; then
  for fw in /usr/share/ovmf/OVMF.fd /usr/share/qemu/OVMF.fd; do
    if [ -f "${fw}" ]; then FIRMWARE_ARGS=(-bios "${fw}"); break; fi
  done
fi
if [ "${#FIRMWARE_ARGS[@]}" -eq 0 ]; then
  warn "no OVMF firmware found (apt install ovmf); booting legacy BIOS instead of UEFI."
fi

exec qemu-system-x86_64 \
  -machine q35,accel="${ACCEL}" \
  -m 4096 -smp 2 \
  -cpu "${CPU}" \
  -drive file="${DISK}",if=virtio,format=qcow2 \
  -cdrom "${ISO}" \
  -boot d \
  -vga virtio -display gtk \
  -device intel-hda -device hda-duplex \
  "${FIRMWARE_ARGS[@]}"
