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
docker run --rm -i --platform linux/amd64 \
    -v "$native/rootfs:/base:ro" -v "$here/bin/alpengleam:/launcher:ro" \
    -v "$base/scripts:/src/scripts:ro" -v "$base/editions.toml:/src/editions.toml:ro" \
    -v "$base/system/backends/appliance:/src/system/backends/appliance:ro" \
    -v "$here/build:/build" alpine:3.24 sh -eu < "$here/scripts/gaming-runtime.sh"
cp "$native/vmlinuz" "$here/build/vmlinuz"
