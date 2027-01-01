#!/bin/sh
# Run inside the same Alpine release as the Alpenglow hardware desktop.
set -eu
# Build against Gamescope's pinned wlroots before installing Cage's system headers.
apk add --no-cache curl >/dev/null
sh /gleam/scripts/gamescope.sh
apk add --no-cache cpio lz4 xwayland xkbcomp mesa-vulkan-ati mesa-vulkan-swrast \
    mesa-dri-gallium vulkan-tools foot ncurses-terminfo dbus dbus-dev build-base meson \
    wayland-dev wayland-protocols wlroots0.20-dev libxkbcommon-dev >/dev/null

# Alpine 3.24 ships Cage 0.3.0, which can give an unmapped fullscreen client a 1×1 surface.
curl --fail --location --retry 3 --silent --show-error -o /tmp/cage.tar.gz \
    https://github.com/cage-kiosk/cage/releases/download/v0.3.1/cage-0.3.1.tar.gz
echo 'edafc173b6f56a3e1564933e272a54aaa9fe158d330e6a415d57b44ab880fe2b  /tmp/cage.tar.gz' | sha256sum -c -
mkdir /tmp/cage
tar -xzf /tmp/cage.tar.gz -C /tmp/cage --strip-components=1
meson setup --buildtype=release --wrap-mode=nodownload -Dman-pages=disabled /tmp/kiosk /tmp/cage
meson compile -C /tmp/kiosk
install -s /tmp/kiosk/cage /usr/bin/cage
# shellcheck disable=SC2046 # pkg-config supplies separate compiler and linker flags.
cc -Os -Wall -Wextra -Werror -s /gleam/src/steam-session.c -o /usr/bin/alpengleam-session $(pkg-config --cflags --libs dbus-1)
su -s /bin/sh nobody -c 'timeout 45 sh /gleam/tests/steam-session.sh'

# Diskless boots have no state mount to replace the builder's file owners.
cp -a /base /out
chown -hR 0:0 /out
chown -hR 770:770 /out/var/cache/alpenglow /out/var/lib/alpenglow/browser \
    /out/var/lib/alpenglow/files /out/var/lib/alpenglow/system
chmod 700 /out/var/lib/alpenglow/browser
test -x /out/usr/bin/mktemp || ln -s /bin/busybox /out/usr/bin/mktemp
probe=$(chroot /out /usr/bin/mktemp /tmp/alpengleam.XXXXXXXX)
chroot /out /bin/rm "$probe"
install -m 755 /gleam/bin/alpengleam /out/usr/bin/
install -D -m 755 /gleam/bin/steamos-session-select /out/opt/alpengleam/steamos-session-select
ln -s /opt/alpengleam/steamos-session-select /out/usr/bin/steamos-session-select
install -m 755 /gleam/bin/session-start /out/usr/local/bin/alpenglow-session-start
install -D -m 644 /gleam/bin/desktop.sh /out/etc/alpengleam/desktop.sh
install -D -m 644 /tmp/cage/LICENSE /out/usr/share/licenses/cage/LICENSE
cp -R /usr/share/licenses/gamescope /out/usr/share/licenses/
install -D -m 644 /usr/share/terminfo/f/foot /out/usr/share/terminfo/f/foot
# Foot uses xkbcommon's C.UTF-8 Compose table for dead keys under Wayland.
for file in locale.alias compose.dir en_US.UTF-8/Compose; do
    install -D -m 644 "/usr/share/X11/locale/$file" "/out/usr/share/X11/locale/$file"
done
cp /usr/share/dbus-1/session.conf /out/usr/share/dbus-1/
cp /etc/dbus-1/session.conf /out/etc/dbus-1/
echo 'depends-on = dbus' >> /out/etc/dinit.d/greetd
mkdir -p /out/etc/udev/rules.d
cat > /out/etc/udev/rules.d/71-alpengleam.rules <<'EOF'
SUBSYSTEM=="drm", KERNEL=="renderD*", GROUP="alpenglow", MODE="0660"
SUBSYSTEM=="input", ENV{ID_INPUT_JOYSTICK}=="1", GROUP="alpenglow", MODE="0660"
# Grant playback and mixer access, not PCM microphone capture.
SUBSYSTEM=="sound", KERNEL=="controlC*|pcmC*D*p", GROUP="alpenglow", MODE="0660"
# Steam Input creates virtual gamepads. Do not grant the session the input group.
SUBSYSTEM=="misc", KERNEL=="uinput", GROUP="alpenglow", MODE="0660"
EOF
loader=/lib/ld-musl-x86_64.so.1
mkdir -p /out/usr/share/vulkan/icd.d /out/usr/share/vulkan/implicit_layer.d
cp -R /usr/share/gamescope /out/usr/share/
cp /usr/share/vulkan/icd.d/radeon*.json /usr/share/vulkan/icd.d/lvp*.json /out/usr/share/vulkan/icd.d/
cp /usr/share/vulkan/implicit_layer.d/*gamescope*.json /out/usr/share/vulkan/implicit_layer.d/
for driver in swrast kms_swrast radeonsi; do
    cp -P "/usr/lib/dri/${driver}_dri.so" /out/usr/lib/dri/
done
# Alpine's SDL2 compatibility library loads SDL3 at runtime.
set -- /usr/bin/cage /usr/bin/foot /usr/bin/dbus-run-session /usr/bin/dbus-send /usr/bin/alpengleam-session \
    /usr/bin/gamescope* /usr/bin/Xwayland /usr/bin/xkbcomp /usr/lib/libSDL3.so.0 \
    /usr/lib/libVkLayer_FROG_gamescope*.so /usr/lib/libvulkan_radeon.so \
    /usr/bin/vulkaninfo /usr/lib/libvulkan_lvp.so
if [ "${WITH_FLATPAK:-0}" = 1 ]; then
    apk add --no-cache sdl3-dev sdl3_ttf-dev >/dev/null
    # shellcheck disable=SC2046 # pkg-config supplies separate compiler and linker flags.
    cc -Os -Wall -Wextra -Werror -s /gleam/src/steam-setup.c -o /usr/bin/alpengleam-setup $(pkg-config --cflags --libs sdl3 sdl3-ttf)
    for face in DejaVuSans DejaVuSans-Bold; do test -s "/out/usr/share/fonts/dejavu/$face.ttf"; done
    set -- "$@" /usr/bin/alpengleam-setup
fi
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
grep -q 'sdl => use SDL backend' /tmp/help

if [ "${WITH_FLATPAK:-0}" = 1 ]; then sh /gleam/scripts/steam-runtime.sh; fi
# Verify the inherited seat, account and boot graph before dropping the two unused GUI clients.
ALPENGLOW_EDITION=desktop sh /src/scripts/check-release-rootfs.sh /out
rm /out/usr/bin/alpenglowed /out/usr/bin/alpenglow-greeter
chroot /out /usr/bin/cage -v | grep -F '0.3.1'
chroot /out /usr/bin/foot --version
chroot /out /bin/sh -n /usr/local/bin/alpenglow-session-start
chroot /out /bin/sh -n /usr/bin/alpengleam
# shellcheck disable=SC1091
. /src/scripts/lib/initramfs-codec-identity.sh
initramfs_pack /out /build/initramfs.cpio.lz4
chown "$(stat -c '%u:%g' /build)" /build/initramfs.cpio.lz4
