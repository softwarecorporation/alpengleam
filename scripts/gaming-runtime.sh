#!/bin/sh
# Run inside the same Alpine release as the Alpenglow hardware desktop.
set -eu
apk add --no-cache cpio zstd gamescope xwayland xkbcomp mesa-vulkan-ati mesa-vulkan-swrast vulkan-tools >/dev/null
# Diskless boots have no state mount to replace the builder's file owners.
cp -a /base /out
chown -hR 0:0 /out
chown -hR 770:770 /out/var/cache/alpenglow /out/var/lib/alpenglow/browser \
    /out/var/lib/alpenglow/files /out/var/lib/alpenglow/system
chmod 700 /out/var/lib/alpenglow/browser
install -m 755 /launcher /out/usr/bin/alpengleam
loader=/lib/ld-musl-x86_64.so.1
mkdir -p /out/usr/share/vulkan/icd.d /out/usr/share/vulkan/implicit_layer.d
cp -R /usr/share/gamescope /out/usr/share/
cp /usr/share/vulkan/icd.d/radeon*.json /usr/share/vulkan/icd.d/lvp*.json /out/usr/share/vulkan/icd.d/
cp /usr/share/vulkan/implicit_layer.d/*gamescope*.json /out/usr/share/vulkan/implicit_layer.d/
# Alpine's SDL2 compatibility library loads SDL3 at runtime.
set -- /usr/bin/gamescope* /usr/bin/Xwayland /usr/bin/xkbcomp /usr/lib/libSDL3.so.0 \
    /usr/lib/libVkLayer_FROG_gamescope*.so /usr/lib/libvulkan_radeon.so \
    /usr/bin/vulkaninfo /usr/lib/libvulkan_lvp.so
for file do
    cp -L "$file" "/out$file"
    "$loader" --list "$file"
done > /tmp/deps
awk -v loader="$loader" '$2 == "=>" && $3 != loader && !seen[$3]++ {print $3}' /tmp/deps > /tmp/libs
while IFS= read -r lib; do
    test -e "/out/usr/lib/${lib##*/}" || cp -L "$lib" /out/usr/lib/
done < /tmp/libs
for file do chroot /out "$loader" --list "$file" >/dev/null; done
chroot /out /usr/bin/gamescope --help > /tmp/help 2>&1 || { cat /tmp/help >&2; exit 1; }
grep -q 'wayland => use Wayland backend' /tmp/help

ALPENGLOW_EDITION=desktop sh /src/scripts/check-release-rootfs.sh /out
# shellcheck disable=SC1091
. /src/scripts/lib/initramfs-codec-identity.sh
initramfs_pack /out /build/initramfs.cpio.zst
chown "$(stat -c '%u:%g' /build)" /build/initramfs.cpio.zst
