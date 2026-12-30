#!/bin/sh
# Run inside the same Alpine release as the Alpenglow hardware desktop.
set -eu
owner=$(stat -c '%u:%g' /out)
trap 'chown -R "$owner" /out/usr/share/gamescope /out/usr/share/vulkan' EXIT
apk add --no-cache gamescope xwayland xkbcomp mesa-vulkan-ati mesa-vulkan-swrast vulkan-tools >/dev/null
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
