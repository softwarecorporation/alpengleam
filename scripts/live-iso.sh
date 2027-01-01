#!/bin/sh
# Boot the same kernel and initramfs from a diskless ISO or a writable VM disk.
set -eu
cd "$(dirname "$0")/../build"
test -s vmlinuz && test -s initramfs.cpio.lz4 || { echo 'Run scripts/compose.sh first.' >&2; exit 1; }
work=$(mktemp -d ./live.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 3 https://github.com/limine-bootloader/limine/releases/download/v12.4.0/limine-binary.tar.xz \
    -o "$work/limine.tar.xz"
echo "4e788c85c427c3e12c7592938e3b0f49853e7f150fa470b37ac931371e079e8e  $work/limine.tar.xz" | sha256sum -c -
tar -xJf "$work/limine.tar.xz" -C "$work"
limine=$work/limine-binary
make -C "$limine"
iso=alpengleam-x86_64.iso
boot=$work/root/boot
mkdir -p "$boot/limine" "$work/root/EFI/BOOT"
ln vmlinuz initramfs.cpio.lz4 "$boot/"
cp "$limine/BOOTX64.EFI" "$work/root/EFI/BOOT/"
cp "$limine/LICENSE" "$limine/limine-bios.sys" "$limine/limine-bios-cd.bin" "$limine/limine-uefi-cd.bin" "$boot/limine/"
boot_config() {
    cat > "$boot/limine/limine.conf" <<EOF
timeout: 1
verbose: no

/$1
  protocol: linux
  path: boot():/boot/vmlinuz
  cmdline: console=ttyS0,115200 $2 init=/init quiet
  module_path: boot():/boot/initramfs.cpio.lz4
EOF
}

# The ISO never writes to an attached state disk.
boot_config 'Alpengleam live' alpenglow.live=1
xorriso -as mkisofs -o "$work/$iso" -V ALPENGLEAM -r -J \
    -b boot/limine/limine-bios-cd.bin -no-emul-boot -boot-load-size 4 -boot-info-table \
    --efi-boot boot/limine/limine-uefi-cd.bin -efi-boot-part --efi-boot-image --protective-msdos-label \
    "$work/root"
"$limine/limine" bios-install "$work/$iso"

# Make a self-contained QEMU disk without loop devices or privileged mounts.
# Only format new files in the private build directory, never a host device.
disk=alpengleam-x86_64.qcow2
boot_config Alpengleam alpenglow.state=PARTLABEL=alpengleam-state
esp_mib=512
state_mib=16384
truncate -s "${esp_mib}M" "$work/esp"
mformat -i "$work/esp" -F -v ALPENGLEAM ::
mcopy -i "$work/esp" -s "$work/root/EFI" "$boot" ::/
truncate -s "${state_mib}M" "$work/state"
set -- --block_size=4096 -L alpengleam-state
if command -v mkfs.bcachefs >/dev/null; then
    mkfs.bcachefs "$@" "$work/state"
else
    docker run --rm -v "$PWD/$work/state:/state.img" alpine:3.23 sh -ec \
        'apk add --no-cache bcachefs-tools >/dev/null; mkfs.bcachefs "$@" /state.img' sh "$@"
fi
raw=$work/disk.raw
# 1 MiB before the ESP, plus the BIOS loader and space for the backup GPT.
truncate -s "$((esp_mib + state_mib + 4))M" "$raw"
sgdisk -o -n "1:2048:+${esp_mib}M" -t 1:ef00 -c 1:alpengleam-boot \
    -n "2:0:+${state_mib}M" -t 2:8300 -c 2:alpengleam-state \
    -n 3:0:+1M -t 3:ef02 -c 3:Limine -A 3:set:2 "$raw"
dd if="$work/esp" of="$raw" bs=1M seek=1 conv=notrunc,sparse status=none
dd if="$work/state" of="$raw" bs=1M seek=$((esp_mib + 1)) conv=notrunc,sparse status=none
"$limine/limine" bios-install "$raw" 3
qemu-img convert -f raw -O qcow2 -c "$raw" "$work/$disk"
qemu-img check "$work/$disk"
mv "$work/$iso" "$iso"
mv "$work/$disk" "$disk"
sha256sum vmlinuz initramfs.cpio.lz4 "$iso" "$disk" > SHA256SUMS
