#!/usr/bin/env bash
# run_in_qemu.sh: boot a UEFI application under QEMU q35 with OVMF and KVM (target sheet, "Emulator").
#
#   run_in_qemu.sh <program.efi> [timeout-seconds]
#
# The program is put at EFI/BOOT/BOOTX64.EFI on a FAT drive QEMU builds from a directory, so OVMF boots
# it with no shell. COM1 (the program's standard output, and the pack's own messages) goes to standard
# output; COM2 (the program's standard error) goes to the file $SILICA_STDERR_FILE (default: discarded). The program ends through the isa-debug-exit device,
# so QEMU's exit status is (n << 1) | 1 for program status n; this script prints the console and exits
# with n (and 124 if the timeout fires first). The program's own exit marker \x02SILICA:EXIT:<n>\x03 is
# on the console as well.
#
# QEMU_NET: none (default), user (a modern virtio-net on QEMU's user network), or tap:<interface> (a modern
# virtio-net on that tap device, e.g. one on a host bridge). The device has no option
# ROM, so the firmware does not try to boot from the network. QEMU_MAC sets its MAC (default 52:54:00:5a:00:01).
set -uo pipefail

[ $# -ge 1 ] || { echo "usage: run_in_qemu.sh <program.efi> [timeout-seconds]" >&2; exit 2; }
efi="$1"
limit="${2:-60}"
ovmf_code="${OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}"
ovmf_vars="${OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}"
accel="${QEMU_ACCEL:-kvm}"
cpu="host"
[ "$accel" = "kvm" ] || cpu="max"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/esp/EFI/BOOT"
cp "$efi" "$work/esp/EFI/BOOT/BOOTX64.EFI"
cp "$ovmf_vars" "$work/vars.fd"

mac="${QEMU_MAC:-52:54:00:5a:00:01}"
case "${QEMU_NET:-none}" in
  none) net=(-net none) ;;
  user) net=(-netdev user,id=n0 -device virtio-net-pci,disable-legacy=on,netdev=n0,mac="$mac",romfile=) ;;
  tap:*) net=(-netdev tap,id=n0,ifname="${QEMU_NET#tap:}",script=no,downscript=no
              -device virtio-net-pci,disable-legacy=on,netdev=n0,mac="$mac",romfile=) ;;
  *) echo "run_in_qemu: QEMU_NET must be none, user or tap:<interface>" >&2; exit 2 ;;
esac

timeout "$limit" qemu-system-x86_64 \
  -machine q35 -accel "$accel" -cpu "$cpu" -m 512 -smp "${QEMU_SMP:-2}" \
  -display none -serial stdio -serial file:"${SILICA_STDERR_FILE:-/dev/null}" -monitor none "${net[@]}" -no-reboot \
  -drive if=pflash,format=raw,readonly=on,file="$ovmf_code" \
  -drive if=pflash,format=raw,file="$work/vars.fd" \
  -drive format=raw,file=fat:rw:"$work/esp" \
  -device isa-debug-exit,iobase=0xf4,iosize=0x04
status=$?
if [ "$status" -eq 124 ]; then
  echo "run_in_qemu: timed out after ${limit}s" >&2
  exit 124
fi
exit $(( status >> 1 ))
