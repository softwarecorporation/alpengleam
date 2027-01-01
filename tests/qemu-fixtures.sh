#!/bin/sh
# Run in a disposable x86_64 Alpine container. Never export the signing key.
set -eu
exec 3>&1 >&2
apk add --no-cache dbus flatpak flatpak-xdg-utils gnupg lbreakouthd vulkan-tools xkbcomp gcc musl-dev linux-headers
cd /tmp
export GNUPGHOME=/tmp/signing
mkdir -m 700 "$GNUPGHOME"
gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Alpengleam QEMU test' ed25519 sign 0
key=$(gpg --batch --with-colons --list-keys | awk -F: '$1 == "fpr" { print $10; exit }')
gpg --batch --export "$key" > test.gpg

# build-export checks for files/ even when exporting usr/ as a runtime.
mkdir -p runtime/files runtime/usr/bin runtime/usr/lib app/files/bin app/export
# Exercise Steam's 32-bit execution path without adding an i386 loader to the host.
keys=/usr/share/apk/keys/x86
apk fetch --no-cache --arch x86 --keys-dir "$keys" busybox-static
apk extract --keys-dir "$keys" --destination app/files busybox-static-*.apk
readelf -h -l -d app/files/bin/busybox.static > elf32
grep -q 'Class:.*ELF32' elf32
grep -q 'Machine:.*Intel 80386' elf32
if grep -Eq 'INTERP|NEEDED' elf32; then exit 1; fi
cp -L /bin/busybox /usr/bin/dbus-send /usr/bin/xkbcomp /usr/bin/flatpak-spawn runtime/usr/bin/
ln -s busybox runtime/usr/bin/sh
loader=/lib/ld-musl-x86_64.so.1
cp -L "$loader" runtime/usr/lib/
for binary in /usr/bin/dbus-send /usr/bin/xkbcomp /usr/bin/flatpak-spawn; do
    "$loader" --list "$binary"
done > deps
awk '$2 == "=>" && !seen[$3]++ {print $3}' deps | while read -r lib; do
    cp -L "$lib" runtime/usr/lib/
done
cat > runtime/metadata <<'EOF'
[Runtime]
name=org.alpengleam.Platform
runtime=org.alpengleam.Platform/x86_64/1
sdk=org.alpengleam.Platform/x86_64/1
EOF
cat > app/metadata <<'EOF'
[Application]
name=org.alpengleam.Switch
runtime=org.alpengleam.Platform/x86_64/1
sdk=org.alpengleam.Platform/x86_64/1
command=switch

[Context]
features=multiarch;
devices=all;
sockets=x11;
EOF
# Match Steam's device visibility inside the offline guest, never on the host.
cc -Os -Wall -Wextra -Werror -o app/files/bin/game-devices /tests/game-devices.c
cat > app/files/bin/switch <<'EOF'
#!/bin/sh
set -eu
test -f /.flatpak-info
test "$(busybox id -u)" = 770
test "$(/app/bin/busybox.static id -u)" = 770
echo 'Sandboxed i386 execution passed'
# Steam checks that the portal can start a child sandbox with a display.
flatpak-spawn /bin/sh -ec 'test -f /.flatpak-info && test -n "$DISPLAY" && test "$(busybox id -u)" = 770'
echo 'Nested Flatpak display passed'
test ! -w /opt/alpengleam/steamos-session-select
for event in /dev/input/event*; do
    test -c "$event" && test ! -r "$event" && test ! -w "$event" || exit 1
done
game-devices
# Read the live server's keymap through Flatpak's X11 socket, not an input device.
xkbcomp -xkb "$DISPLAY" "$XDG_RUNTIME_DIR/server.xkb"
busybox grep -q xkb_symbols "$XDG_RUNTIME_DIR/server.xkb"
echo 'Sandboxed X11 keymap passed'
exec steamos-session-select desktop
EOF
chmod +x app/files/bin/switch
flatpak build-export --gpg-sign="$key" --runtime repo runtime 1
flatpak build-export --gpg-sign="$key" repo app stable

# The game and its data stay on the separate test disk. Only supply missing
# libraries in the guest so the game exercises the image's own SDL and Mesa.
mkdir -p game/lib
cp /usr/bin/lbreakouthd game/
cp -R /usr/share/lbreakouthd game/data
cp -R /var/lbreakouthd game/scores
"$loader" --list /usr/bin/lbreakouthd | awk '$2 == "=>" && $3 ~ /^\/usr\/lib\// {print $3}' | while read -r lib; do
    cp -L "$lib" game/lib/
done
cp /usr/bin/vkcube .
tar cf - test.gpg repo game vkcube >&3
