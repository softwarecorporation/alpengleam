#!/bin/sh
# Run in a disposable x86_64 Alpine container. Never export the signing key.
set -eu
exec 3>&1 >&2
apk add --no-cache dbus flatpak gnupg lbreakouthd vulkan-tools gcc musl-dev linux-headers
cd /tmp
export GNUPGHOME=/tmp/signing
mkdir -m 700 "$GNUPGHOME"
gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Alpengleam QEMU test' ed25519 sign 0
key=$(gpg --batch --with-colons --list-keys | awk -F: '$1 == "fpr" { print $10; exit }')
gpg --batch --export "$key" > test.gpg

# build-export checks for files/ even when exporting usr/ as a runtime.
mkdir -p runtime/files runtime/usr/bin runtime/usr/lib app/files/bin app/export
cp -L /bin/busybox /usr/bin/dbus-send runtime/usr/bin/
ln -s busybox runtime/usr/bin/sh
loader=/lib/ld-musl-x86_64.so.1
cp -L "$loader" runtime/usr/lib/
"$loader" --list /usr/bin/dbus-send | awk '$2 == "=>" {print $3}' | while read -r lib; do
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
devices=all;
EOF
# Match Steam's device visibility inside the offline guest, never on the host.
cc -Os -Wall -Wextra -Werror -o app/files/bin/game-devices /tests/game-devices.c
cat > app/files/bin/switch <<'EOF'
#!/bin/sh
set -eu
test -f /.flatpak-info
test "$(busybox id -u)" = 770
test ! -w /opt/alpengleam/steamos-session-select
for event in /dev/input/event*; do
    test -c "$event" && test ! -r "$event" && test ! -w "$event" || exit 1
done
game-devices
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
