#!/bin/sh
# Use the 3.17 recipe on our 3.24 builder. Gamescope 3.16 requires a DRM
# render device, even when the nested compositor uses software Vulkan.
set -eu
srcdir=$(mktemp -d)
trap 'rm -rf "$srcdir"' EXIT
cd "$srcdir"
aports=https://raw.githubusercontent.com/alpinelinux/aports/78d491501adc970a1926849cb03481b87abdb7c5/community/gamescope
curl -fsSL --retry 3 -o APKBUILD "$aports/APKBUILD"
echo 'e411dac35bd0e2ddcfe308492ddc60b3a29919ce4f5e3f7d5c18f15ab040723e  APKBUILD' | sha256sum -c -
# shellcheck disable=SC1091
. ./APKBUILD
: "${sha512sums:?}" "${makedepends:?}" "${pkgver:?}"
printf '%s\n' "$sha512sums" | sed '/^$/d' > SHA512SUMS
while read -r _ file; do
    case $file in
        *.patch) url=$aports/$file ;;
        *) url=https://distfiles.alpinelinux.org/distfiles/v3.25/$file ;;
    esac
    curl -fsSL --retry 3 -o "$file" "$url"
done < SHA512SUMS
sha512sum -c SHA512SUMS
# shellcheck disable=SC2086 # APKBUILD supplies a whitespace-separated package list.
apk add --no-cache build-base patch pkgconf $makedepends >/dev/null
for archive in *.tar.gz; do tar -xzf "$archive"; done
cd "gamescope-$pkgver"
default_prepare() {
    for file in ../*.patch; do patch -p1 -F0 < "$file"; done
}
prepare
patch -p1 -F0 < /gleam/src/gamescope-software.patch

export CFLAGS=-Os CXXFLAGS='-Os -DRTLD_DEEPBIND=0' CMAKE_POLICY_VERSION_MINIMUM=3.5
meson setup --prefix=/usr --libdir=lib --wrap-mode=nodownload --buildtype=plain \
    -Ddefault_library=static -Davif_screenshots=enabled -Ddrm_backend=enabled \
    -Dinput_emulation=enabled -Dpipewire=enabled -Drt_cap=enabled -Dsdl2_backend=enabled \
    -Dsystem_spirv_headers=true -Denable_openvr_support=false -Denable_tests=false output
meson compile -j2 -C output
meson install --strip --no-rebuild --skip-subprojects -C output
install -D -m 644 LICENSE /usr/share/licenses/gamescope/LICENSE
for project in libliftoff vkroots wlroots; do
    install -m 644 "subprojects/$project/LICENSE" "/usr/share/licenses/gamescope/$project"
done
cp -R subprojects/vkroots/LICENSES /usr/share/licenses/gamescope/
