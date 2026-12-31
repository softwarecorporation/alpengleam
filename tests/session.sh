#!/bin/sh
set -eu

tmp=$(mktemp -d /tmp/alpengleam.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
export XDG_RUNTIME_DIR="$tmp" WAYLAND_DISPLAY=wayland-test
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
test "$1" = gamescope
: > "$XDG_RUNTIME_DIR/supervised"
if [ -e "$XDG_RUNTIME_DIR/switch" ]; then
    echo desktop >&3
    exec alpengleam desktop
fi
exec "$@"
SH
cat > "$tmp/bin/gamescope" <<'SH'
#!/bin/sh
set -eu
: > "$XDG_RUNTIME_DIR/launched"
test "$1 $2 $3 $4 $5" = '--backend wayland --fullscreen --steam --'
if [ -e "$XDG_RUNTIME_DIR/fail-start" ]; then exit 22; fi
shift 5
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
    '--user run --filesystem=/opt/alpengleam:ro --talk-name=com.steampowered.SteamOSManager1 --env=PATH=/opt/alpengleam:/app/bin:/app/utils/bin:/usr/bin com.valvesoftware.Steam -gamepadui -steamos3')
        : > "$XDG_RUNTIME_DIR/steam"
        if [ -e "$XDG_RUNTIME_DIR/fail-client" ]; then exit 37; fi ;;
    *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/flatpak" "$tmp/bin/gamescope" "$tmp/bin/alpengleam-session"
ln -s "$tmp/session" "$tmp/bin/alpengleam"
reject com.valvesoftware.Steam --check
touch "$tmp/app"
reject org.freedesktop.Platform steam
touch "$tmp/runtime"
unset DBUS_SESSION_BUS_ADDRESS
reject 'session bus' steam
export DBUS_SESSION_BUS_ADDRESS="unix:path=$tmp/session-bus"
reject 'Vulkan' --check
reject 'Vulkan' steam
session
test -f "$tmp/desktop"
rm "$tmp/desktop"
touch "$tmp/drm"
session --check
test ! -e "$tmp/launched"
test ! -e "$tmp/steam"
session
test -f "$tmp/supervised"
test -f "$tmp/launched"
test -f "$tmp/steam"
test ! -e "$tmp/desktop"

# A driver can pass vulkaninfo but fail to start the compositor.
touch "$tmp/fail-start"
if session steam; then exit 1; else test "$?" = 22; fi
test ! -e "$tmp/desktop"
session
test -f "$tmp/desktop"
rm "$tmp/fail-start" "$tmp/desktop"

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
test "$(wc -l < "$tmp/desktop")" -eq 1
for result in "$tmp"/alpengleam.*; do test ! -e "$result"; done
echo 'Session tests passed.'
