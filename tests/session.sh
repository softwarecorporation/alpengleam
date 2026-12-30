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
reject Usage --native
reject 'Wayland socket' --check
grep -F GPU "$tmp/log"
grep -F gamescope "$tmp/log"
grep -F flatpak "$tmp/log"
ln -s /dev/null "$tmp/renderD128"
ln -s "$(command -v grep)" "$tmp/bin/grep"
cat > "$tmp/bin/vulkaninfo" <<'SH'
#!/bin/sh
echo 'deviceName = llvmpipe'
if [ -f "$XDG_RUNTIME_DIR/drm" ]; then echo 'VK_EXT_physical_device_drm : extension revision 1'; fi
SH
chmod +x "$tmp/bin/vulkaninfo"
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$tmp/$WAYLAND_DISPLAY"
cat > "$tmp/bin/gamescope" <<'SH'
#!/bin/sh
set -eu
: > "$XDG_RUNTIME_DIR/launched"
test "$1 $2 $3 $4" = '--backend wayland --fullscreen --'
shift 4
exec "$@"
SH
cat > "$tmp/bin/test app" <<'SH'
#!/bin/sh
printf '%s\000' "$@" > "$XDG_RUNTIME_DIR/args"
SH
chmod +x "$tmp/bin/gamescope" "$tmp/bin/test app"
reject flatpak
reject 'Native program' --native missing
session --check --native 'test app'
test ! -e "$tmp/launched"
test ! -e "$tmp/args"
set -- 'a b' '' '*' "\$(exit 42)" '--check' 'two
lines'
printf '%s\000' "$@" > "$tmp/expected"
session --native 'test app' "$@"
cmp "$tmp/expected" "$tmp/args"
test ! -e "$tmp/launched" || { echo 'Gamescope launched on a software-only GPU' >&2; exit 1; }
rm "$tmp/args"
touch "$tmp/drm"
session --native 'test app' "$@"
cmp "$tmp/expected" "$tmp/args"
rm "$tmp/launched"

cat > "$tmp/bin/flatpak" <<'SH'
#!/bin/sh
case "$*" in
    'info --show-runtime com.valvesoftware.Steam')
        test -f "$XDG_RUNTIME_DIR/app" || exit 1
        echo org.freedesktop.Platform/x86_64/25.08 ;;
    'info --runtime org.freedesktop.Platform/x86_64/25.08') test -f "$XDG_RUNTIME_DIR/runtime" ;;
    'run com.valvesoftware.Steam -gamepadui') : > "$XDG_RUNTIME_DIR/steam" ;;
    *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/flatpak"
reject com.valvesoftware.Steam --check
touch "$tmp/app"
reject org.freedesktop.Platform
touch "$tmp/runtime"
rm "$tmp/drm"
reject 'Vulkan' --check
reject 'Vulkan'
touch "$tmp/drm"
session --check
test ! -e "$tmp/launched"
test ! -e "$tmp/steam"
session
test -f "$tmp/launched"
test -f "$tmp/steam"
echo 'Session tests passed.'
