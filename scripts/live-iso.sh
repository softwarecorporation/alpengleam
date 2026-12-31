#!/bin/sh
# Boot the exact release pair, with no installer and no writes to attached disks.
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
cat > "$boot/limine/limine.conf" <<'EOF'
timeout: 1
verbose: no

/Alpengleam live
  protocol: linux
  path: boot():/boot/vmlinuz
  cmdline: console=ttyS0,115200 alpenglow.live=1 init=/init quiet
  module_path: boot():/boot/initramfs.cpio.lz4
EOF
xorriso -as mkisofs -o "$work/$iso" -V ALPENGLEAM -r -J \
    -b boot/limine/limine-bios-cd.bin -no-emul-boot -boot-load-size 4 -boot-info-table \
    --efi-boot boot/limine/limine-uefi-cd.bin -efi-boot-part --efi-boot-image --protective-msdos-label \
    "$work/root"
"$limine/limine" bios-install "$work/$iso"
mv "$work/$iso" "$iso"
sha256sum vmlinuz initramfs.cpio.lz4 "$iso" > SHA256SUMS
