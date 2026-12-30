#!/bin/sh
set -eu
here=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
base=$(CDPATH='' cd -- "${1:?provide an Alpenglow checkout}" && pwd)
pin=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["softwarecorporation/alpenglow"]["sha"])' "$here/upstream.json")
[ "$(git -C "$base" rev-parse HEAD)" = "$pin" ] || { echo "Expected Alpenglow $pin" >&2; exit 1; }
native=$base/build/native
test -x "$native/rootfs/usr/bin/alpenglowed"
test -f "$native/rootfs/usr/lib/libvulkan_intel.so"
test -s "$native/vmlinuz"
mkdir -p "$here/build"
stage=$(mktemp -d "$here/build/.root.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
cp -a "$native/rootfs/." "$stage/"
install -m 755 "$here/bin/alpengleam" "$stage/usr/bin/alpengleam"
docker run --rm -i --platform linux/amd64 -v "$stage:/out" alpine:3.24 sh -eu < "$here/scripts/gaming-runtime.sh"
ALPENGLOW_EDITION=desktop sh "$base/scripts/check-release-rootfs.sh" "$stage"
# shellcheck disable=SC1091
. "$base/scripts/lib/initramfs-codec-identity.sh"
initramfs_pack "$stage" "$here/build/initramfs.cpio.zst"
cp "$native/vmlinuz" "$here/build/vmlinuz"
