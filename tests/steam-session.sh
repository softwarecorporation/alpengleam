#!/bin/sh
# Alpine 3.24: apk add --no-cache gcc musl-dev pkgconf dbus-dev dbus
# cc -Os -Wall -Wextra -Werror -o /tmp/alpengleam-session src/steam-session.c $(pkg-config --cflags --libs dbus-1)
# su -s /bin/sh nobody -c 'timeout 30 sh tests/steam-session.sh /tmp/alpengleam-session'
set -eu

if [ "$(id -u)" = 0 ]; then
    echo 'Run the session tests as a regular user.' >&2
    exit 77
fi
session=${1:-alpengleam-session}
tmp=$(mktemp -d /tmp/alpengleam-session.XXXXXXXX)
supervisor='' bus='' unrelated=''
cleanup() {
    for pid in "$supervisor" "$bus" "$unrelated"; do
        if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; fi
    done
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
export tmp PATH="$tmp:$PATH" WAYLAND_DISPLAY=wayland-original DISPLAY=:7
export service=com.steampowered.SteamOSManager1
export object=/com/steampowered/SteamOSManager1
export method=$service.SessionManagement1.SwitchToDesktopMode
unset ALPENGLEAM_DESKTOP

cat > "$tmp/alpengleam" <<'SH'
#!/bin/sh
set -eu
echo "$$" >> "$tmp/desktop"
test "$#" = 1
test "$1" = desktop
test "$WAYLAND_DISPLAY" = wayland-original
test "$DISPLAY" = :7
test -f "$tmp/term"
for file in "$tmp"/*.pid; do test ! -d "/proc/$(cat "$file")"; done
SH
cat > "$tmp/game" <<'SH'
#!/bin/sh
set -eu
test "$#" = 2
test "$1" = --
test "$2" = 'one * argument'
export WAYLAND_DISPLAY=wayland-game DISPLAY=:93
dbus-send --session --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus.NameHasOwner "string:$service" | grep -q 'boolean true'
echo "$$" > "$tmp/game.pid"
trap ': > "$tmp/term"; exit 0' TERM
if [ "$scenario" = switch ]; then
    setsid sh -c 'trap "" TERM; echo "$$" > "$tmp/detached.pid"; exec sleep 60' &
    while [ ! -s "$tmp/detached.pid" ]; do sleep 0.02; done
fi
sleep 60 &
echo "$!" > "$tmp/worker.pid"
: > "$tmp/ready"
if [ "$scenario" = switch ]; then
    # Like Steam, the caller lives inside the group about to be stopped.
    while [ ! -e "$tmp/switch" ]; do sleep 0.02; done
    dbus-send --session --print-reply --reply-timeout=2000 --dest="$service" \
        "$object" "$method" > "$tmp/ack"
fi
wait "$!" 2>/dev/null || :
SH
chmod +x "$tmp/alpengleam" "$tmp/game"

wait_for() {
    attempts=0
    while [ ! -e "$1" ]; do
        attempts=$((attempts + 1))
        if [ "$attempts" -gt 250 ]; then echo "Timed out waiting for $1" >&2; exit 1; fi
        sleep 0.02
    done
}

start_game() {
    rm -f "$tmp"/*.pid "$tmp/ready" "$tmp/term"
    scenario=$1 "$session" --report-switch "$tmp/game" -- 'one * argument' 3> "$tmp/result" &
    supervisor=$!
    wait_for "$tmp/ready"
}

reject() {
    error=$1
    shift
    if dbus-send --session --print-reply --reply-timeout=2000 --dest="$service" "$@" > "$tmp/reply" 2>&1; then
        echo "Accepted $*" >&2
        exit 1
    fi
    grep -Fq "org.freedesktop.DBus.Error.$error" "$tmp/reply" || { cat "$tmp/reply" >&2; exit 1; }
    test ! -e "$tmp/desktop"
    kill -0 "$(cat "$tmp/game.pid")"
}

dbus-run-session -- "$session" true
status=0
dbus-run-session -- "$session" sh -s <<'SH' || status=$?
sleep 60 &
echo "$!" > "$tmp/orphan.pid"
exit 23
SH
test "$status" = 23
test ! -d "/proc/$(cat "$tmp/orphan.pid")"
if dbus-run-session -- "$session" "$tmp/missing"; then exit 1; fi
test ! -e "$tmp/desktop"

# Own this bus so the disconnect check cannot affect the caller's session.
export DBUS_SESSION_BUS_ADDRESS="unix:path=$tmp/bus"
dbus-daemon --session --nofork --address="$DBUS_SESSION_BUS_ADDRESS" &
bus=$!
wait_for "$tmp/bus"
sleep 60 &
unrelated=$!
start_game switch
if "$session" touch "$tmp/duplicate"; then exit 1; fi
test ! -e "$tmp/duplicate"
dbus-send --session --type=signal --dest="$service" "$object" "$method"
reject UnknownMethod /elsewhere "$method"
reject UnknownMethod "$object" org.example.Other.SwitchToDesktopMode
reject UnknownMethod "$object" "$service.SessionManagement1.SwitchToGameMode"
reject InvalidArgs "$object" "$method" string:unexpected
kill -0 "$(cat "$tmp/detached.pid")"
: > "$tmp/switch"
wait_for "$tmp/desktop"
wait "$supervisor"
test "$(cat "$tmp/desktop")" = "$supervisor"
supervisor=
grep -q '^method return' "$tmp/ack" || { echo 'Game did not receive the reply.' >&2; exit 1; }
test "$(wc -l < "$tmp/ack")" -eq 1
kill -0 "$unrelated"
rm "$tmp/desktop"
grep -qx desktop "$tmp/result"

# A Steam launch from a shell should return to it, not start a second shell.
export ALPENGLEAM_DESKTOP=1
selector=$(dirname "$0")/../bin/steamos-session-select
for target in desktop plasma plasma-wayland; do
    start_game nested
    if sh "$selector" gamescope; then exit 1; fi
    kill -0 "$supervisor"
    sh "$selector" "$target"
    wait "$supervisor"
    supervisor=
    grep -qx desktop "$tmp/result"
    test ! -e "$tmp/desktop"
    test -e "$tmp/term"
    kill -0 "$unrelated"
done
unset ALPENGLEAM_DESKTOP

start_game disconnect
kill "$bus"
wait "$bus" 2>/dev/null || :
bus=
if wait "$supervisor"; then exit 1; fi
supervisor=
test ! -s "$tmp/result"
test ! -e "$tmp/desktop"
test -e "$tmp/term"
for file in "$tmp"/*.pid; do test ! -d "/proc/$(cat "$file")"; done
kill -0 "$unrelated"
echo 'Steam session tests passed.'
