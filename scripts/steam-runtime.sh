#!/bin/sh
# Optional user Flatpak runtime for the assembled musl desktop in /out.
set -eu
umask 022
loader=/lib/ld-musl-x86_64.so.1
test -x "/out$loader" || { echo "steam-runtime: missing /out$loader" >&2; exit 1; }

# OSTree unpacks compressed Flathub deltas into anonymous files here.
install -d -m 1777 /out/var/tmp

# Ship the trust root, not Steam. Flatpak reads the same pinned repository
# metadata for the app and its runtime after the player chooses Install.
data=/out/usr/share/alpengleam
mkdir -p "$data"
curl -fsSL --retry 3 https://dl.flathub.org/repo/flathub.flatpakrepo -o "$data/flathub.flatpakrepo"
echo "3371dd250e61d9e1633630073fefda153cd4426f72f4afa0c3373ae2e8fea03a  $data/flathub.flatpakrepo" | sha256sum -c -
{
    echo '[Flatpak Ref]'
    echo 'Name=com.valvesoftware.Steam'
    echo 'Branch=stable'
    echo 'IsRuntime=false'
    echo 'SuggestRemoteName=flathub'
    echo 'RuntimeRepo=file:///usr/share/alpengleam/flathub.flatpakrepo'
    grep -E '^(Url|GPGKey)=' "$data/flathub.flatpakrepo"
} > "$data/steam.flatpakref"

# Keep Alpine's accounts, package DB, privileged helpers and the builder's
# local trust roots out of the image. Only use files from signed packages.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
apk --root "$stage" --initdb --no-cache --no-scripts \
    --keys-dir /etc/apk/keys --repositories-file /etc/apk/repositories \
    add flatpak gpgv ca-certificates-bundle pipewire pipewire-pulse pipewire-udev \
        wireplumber alsa-lib alsa-ucm-conf >/dev/null

copy_missing() {
    test -e "/out$2" || test -L "/out$2" || install -D -m "$1" "$stage$2" "/out$2"
}

# GPGME and D-Bus launch these helpers by name, not through ELF dependencies.
set -- /usr/bin/flatpak /usr/bin/bwrap /usr/bin/xdg-dbus-proxy \
    /usr/bin/gpg /usr/bin/gpgv /usr/bin/gpgconf /usr/bin/gpg-connect-agent \
    /usr/bin/gpg-agent /usr/libexec/keyboxd \
    /usr/libexec/flatpak-session-helper /usr/libexec/flatpak-portal \
    /usr/bin/pipewire /usr/bin/wireplumber

# Steam uses the Pulse protocol. PipeWire and its session manager load the
# protocol, device and policy modules at runtime, outside the ELF link graph.
cp -P "$stage/usr/bin/pipewire-pulse" /out/usr/bin/
for dir in pipewire wireplumber alsa alsa-card-profile; do
    cp -a "$stage/usr/share/$dir" /out/usr/share/
done
copy_missing 644 /usr/lib/udev/rules.d/90-pipewire-alsa.rules
for plugin in "$stage"/usr/lib/pipewire-*/*.so "$stage"/usr/lib/spa-*/*/*.so \
    "$stage"/usr/lib/wireplumber-*/*.so; do
    set -- "$@" "${plugin#"$stage"}"
done
for file do
    copy_missing 755 "$file"
    chroot "$stage" "$loader" --list "$file"
done > "$stage/deps"
awk -v loader="$loader" '$2 == "=>" && $3 != loader && !seen[$3]++ {print $3}' \
    "$stage/deps" > "$stage/libs"
while IFS= read -r lib; do
    copy_missing 644 "$lib"
done < "$stage/libs"

copy_missing 644 /usr/share/dbus-1/services/org.freedesktop.Flatpak.service
copy_missing 644 /usr/share/dbus-1/services/org.freedesktop.portal.Flatpak.service
copy_missing 644 /etc/ssl/certs/ca-certificates.crt
cp -Pn "$stage/etc/ssl/cert.pem" /out/etc/ssl/

for file do chroot /out "$loader" --list "$file" >/dev/null; done
chroot /out /usr/bin/flatpak --version

# The portal also opens the system repo when Steam starts a nested sandbox
# from a per-user installation. Initialize it empty, before the image boots.
# Run outside the chroot: OSTree links anonymous files through /proc/self/fd.
test ! -e /out/var/lib/flatpak/repo
FLATPAK_SYSTEM_DIR=/out/var/lib/flatpak LD_LIBRARY_PATH="$stage/usr/lib:$stage/lib" \
    "$stage/usr/bin/flatpak" --system repair
test -s /out/var/lib/flatpak/repo/config
