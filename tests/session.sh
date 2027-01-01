#!/bin/sh
set -eu

tmp=$(mktemp -d /tmp/alpengleam.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
export XDG_RUNTIME_DIR="$tmp" WAYLAND_DISPLAY=wayland-test
unset DISPLAY ALPENGLEAM_DESKTOP TEST_MODE
mkdir "$tmp/bin"
# Redirect only the device directory, without a production GPU check override.
sed "s|/dev/dri/|$tmp/|g" "$(dirname "$0")/../bin/alpengleam" > "$tmp/session"
chmod +x "$tmp/session"
printf '#!/bin/sh\necho 0\n' > "$tmp/bin/id"
chmod +x "$tmp/bin/id"

session() {
    PATH=$tmp/bin "$tmp/session" "$@"
}

reject() {
    expected=$1
    shift
    if session "$@" > "$tmp/log" 2>&1; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
    grep -F "$expected" "$tmp/log" || { cat "$tmp/log" >&2; exit 1; }
    test ! -e "$tmp/launched"
}

reject 'not root'
if [ "$(id -u)" = 0 ]; then
    echo 'Run unprivileged to test launch behavior.' >&2
    exit 77
fi
rm "$tmp/bin/id"
ln -s "$(command -v id)" "$tmp/bin/id"
reject Usage --native program
reject Usage desktop extra
reject Usage kiosk
reject 'Wayland socket' --check
ln -s /dev/null "$tmp/renderD128"
ln -s "$(command -v grep)" "$tmp/bin/grep"
ln -s "$(command -v mktemp)" "$tmp/bin/mktemp"
ln -s "$(command -v rm)" "$tmp/bin/rm"
cat > "$tmp/bin/vulkaninfo" <<'SH'
#!/bin/sh
echo 'deviceName = llvmpipe'
if [ -f "$XDG_RUNTIME_DIR/drm" ]; then echo 'VK_EXT_physical_device_drm : extension revision 1'; fi
SH
chmod +x "$tmp/bin/vulkaninfo"
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$tmp/$WAYLAND_DISPLAY"
cat > "$tmp/bin/foot" <<'SH'
#!/bin/sh
set -eu
test "$1" = --fullscreen
while [ "$#" -gt 2 ]; do shift; done
test "$1" = /bin/sh && test "$2" = -i || exit 1
echo opened >> "$XDG_RUNTIME_DIR/desktop"
if [ -e "$XDG_RUNTIME_DIR/switch" ]; then exit 23; fi
SH
chmod +x "$tmp/bin/foot"
session --check desktop
test ! -e "$tmp/desktop"
session desktop
test -f "$tmp/desktop"
rm "$tmp/desktop"
reject Flatpak steam
test ! -e "$tmp/desktop"
session
test -f "$tmp/desktop"
rm "$tmp/desktop"

cat > "$tmp/bin/alpengleam-session" <<'SH'
#!/bin/sh
set -eu
if [ "$1" = --report-switch ]; then shift; fi
: > "$XDG_RUNTIME_DIR/supervised"
if [ -e "$XDG_RUNTIME_DIR/switch" ]; then
    echo desktop >&3
    exec alpengleam desktop
fi
exec "$@"
SH
cat > "$tmp/bin/alpengleam-setup" <<'SH'
#!/bin/sh
set -eu
if [ "$1" = display ]; then
    test "$SDL_VIDEO_DRIVER" = wayland
    test -n "${TEST_MODE-}" || exit 1
    echo "$TEST_MODE"
    exit 0
fi
echo "$1" >> "$XDG_RUNTIME_DIR/setup"
if [ "$1" = install ] && [ -e "$XDG_RUNTIME_DIR/consent" ]; then
    : > "$XDG_RUNTIME_DIR/app"
    : > "$XDG_RUNTIME_DIR/runtime"
    exit 0
fi
exit 2
SH
cat > "$tmp/bin/gamescope" <<'SH'
#!/bin/sh
set -eu
test "$1 $3" = '--backend --fullscreen'
echo "$2" > "$XDG_RUNTIME_DIR/launched"
shift 3
if [ "$1" = -W ]; then
    test "$3" = -H
    echo "${2}x${4}" > "$XDG_RUNTIME_DIR/resolution"
    shift 4
fi
test "$1 $2" = '--steam --'
if [ -e "$XDG_RUNTIME_DIR/fail-start" ]; then exit 22; fi
shift 2
if [ -e "$XDG_RUNTIME_DIR/mask-result" ]; then "$@" || :; exit 0; fi
exec "$@"
SH
cat > "$tmp/bin/flatpak" <<'SH'
#!/bin/sh
case "$*" in
    '--user info --show-runtime com.valvesoftware.Steam')
        test -f "$XDG_RUNTIME_DIR/app" || exit 1
        echo org.freedesktop.Platform/x86_64/25.08 ;;
    '--user info runtime/org.freedesktop.Platform/x86_64/25.08') test -f "$XDG_RUNTIME_DIR/runtime" ;;
    '--user info runtime/org.freedesktop.Platform.Compat.i386/x86_64/25.08') test -f "$XDG_RUNTIME_DIR/compat" ;;
    '--user run --filesystem=/opt/alpengleam:ro --talk-name=com.steampowered.SteamOSManager1 --env=PATH=/opt/alpengleam:/app/bin:/app/utils/bin:/usr/bin com.valvesoftware.Steam -gamepadui -steamos3')
        : > "$XDG_RUNTIME_DIR/steam"
        if [ -e "$XDG_RUNTIME_DIR/fail-client" ]; then exit 37; fi ;;
    *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/flatpak" "$tmp/bin/gamescope" "$tmp/bin/alpengleam-session" "$tmp/bin/alpengleam-setup"
ln -s "$tmp/session" "$tmp/bin/alpengleam"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$tmp/session-bus" DISPLAY=:0
reject com.valvesoftware.Steam --check
test ! -e "$tmp/setup"
session
test "$(cat "$tmp/setup")" = install
test -f "$tmp/desktop" && test ! -e "$tmp/steam"
rm "$tmp/desktop" "$tmp/setup"
touch "$tmp/app"
reject org.freedesktop.Platform --check steam
touch "$tmp/runtime"
reject Compat.i386 --check steam
touch "$tmp/compat"
unset DBUS_SESSION_BUS_ADDRESS
reject 'session bus' steam
export DBUS_SESSION_BUS_ADDRESS="unix:path=$tmp/session-bus"
mv "$tmp/bin/gamescope" "$tmp/bin/disabled"
reject Gamescope --check
mv "$tmp/bin/disabled" "$tmp/bin/gamescope"

# A missing Pulse server makes the 32-bit Steam client abort before sign-in.
reject PulseAudio --check steam
reject PulseAudio steam
session
test "$(cat "$tmp/setup")" = retry
test -f "$tmp/desktop" && test ! -e "$tmp/steam"
rm "$tmp/desktop" "$tmp/setup"
mkdir "$tmp/pulse"
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$tmp/pulse/native"

# Installing from the boot prompt should start the client in the same session,
# even on a 2D QEMU GPU. Never report a shell as a successful Steam launch.
rm "$tmp/app" "$tmp/runtime"
touch "$tmp/consent"
(TEST_MODE=1280x800 session)
test "$(head -1 "$tmp/setup")" = install
test -f "$tmp/steam" && test -f "$tmp/supervised"
grep -qx sdl "$tmp/launched"
grep -qx 1280x800 "$tmp/resolution"
rm "$tmp/resolution"
rm "$tmp/consent" "$tmp/steam" "$tmp/setup" "$tmp/supervised" "$tmp/launched"
rm -f "$tmp/desktop"
session --check steam
test ! -e "$tmp/setup" && test ! -e "$tmp/steam"
touch "$tmp/switch"
if session; then exit 1; else test "$?" = 23; fi
test "$(wc -l < "$tmp/desktop")" -eq 1
test ! -e "$tmp/setup"
rm "$tmp/switch" "$tmp/desktop"
touch "$tmp/drm"
session --check
test ! -e "$tmp/launched"
test ! -e "$tmp/steam"
(TEST_MODE=1920x1080 session steam)
test -f "$tmp/supervised"
grep -qx wayland "$tmp/launched"
grep -qx 1920x1080 "$tmp/resolution"
rm "$tmp/resolution"
session steam
test ! -e "$tmp/resolution"
test -f "$tmp/steam"
test ! -e "$tmp/desktop"

# A driver can pass vulkaninfo but fail to start the compositor.
touch "$tmp/fail-start"
if session steam; then exit 1; else test "$?" = 22; fi
test ! -e "$tmp/desktop"
session
test "$(cat "$tmp/setup")" = retry
test -f "$tmp/desktop"
rm "$tmp/fail-start" "$tmp/desktop" "$tmp/setup"

# Closing the switched shell must not start a second Desktop session.
touch "$tmp/switch"
if session; then exit 1; else test "$?" = 23; fi
test "$(wc -l < "$tmp/desktop")" -eq 1
rm "$tmp/switch" "$tmp/desktop"

# Gamescope can exit successfully even if flatpak run failed.
touch "$tmp/fail-client"
if session steam; then exit 1; else test "$?" = 37; fi
touch "$tmp/mask-result"
if session steam; then exit 1; else test "$?" = 37; fi
test ! -e "$tmp/desktop"
session
test "$(cat "$tmp/setup")" = retry
test "$(wc -l < "$tmp/desktop")" -eq 1
for result in "$tmp"/alpengleam.*; do test ! -e "$result"; done
echo 'Session tests passed.'
