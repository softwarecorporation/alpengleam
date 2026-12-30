# Alpengleam

An experimental x86_64 gaming build of [Alpenglow](https://github.com/softwarecorporation/alpenglow). It keeps the musl desktop and adds Gamescope, Xwayland and Radeon Vulkan support to a copy of the hardware root filesystem. Alpenglow Fast and the original desktop stay unchanged.

## Build a kernel and initramfs

Use a fresh Linux build directory with Alpenglow's desktop build dependencies, Docker, Python 3, cpio and zstd. From this repository, with neither sibling checkout present:

```sh
git clone https://github.com/softwarecorporation/alpenglow ../alpenglow
git -C ../alpenglow checkout --detach "$(python3 -c 'import json; print(json.load(open("upstream.json"))["softwarecorporation/alpenglow"]["sha"])')"
git clone --depth 1 https://github.com/softwarecorporation/alpenglowed ../alpenglowed
ALPENGLOW_EDITION=desktop GRAPHICS_BACKEND=hardware KERNEL_BUILD=1 BUILD_ONLY=1 sh ../alpenglow/scripts/boot-native.sh
sh scripts/compose.sh ../alpenglow
```

Boot `build/vmlinuz` with `build/initramfs.cpio.zst` using Alpenglow's diskless boot settings. These are developer artifacts. There is no Alpengleam installer or hardware support guarantee. The Alpenglow revision is pinned; the sibling compositor and Alpine 3.24 packages follow their current versions.

## Start a session

From a regular user's Wayland session with access to a GPU render node, run `alpengleam --check --native PROGRAM` and then `alpengleam --native PROGRAM` with an installed musl-compatible game. The check verifies prerequisites, not Vulkan rendering.

For Steam, provision Flatpak, `com.valvesoftware.Steam` and its runtime separately, then run `alpengleam --check` and `alpengleam`. The launcher requests gamepad mode. Neither Flatpak nor Steam, Proton or a glibc runtime ships in this build. Steam and physical GPU play are unverified.

## Review upstream changes

At 06:27 UTC daily, [Review upstream pins](../../actions/workflows/upstreams.yml) compares the newest published Alpenglow release (including prereleases) and the default branches of Bazzite, CachyOS packages, Linux and Proton with `upstream.json`. When revisions change, the job posts comparisons in its summary and refreshes `automation/upstream-pins`. Review that branch against `main` before merging. Keep local adaptations on separate branches.

Only the Alpenglow pin selects build input. Bazzite and CachyOS are design and patch references. Review their changes and licenses before porting them; the job never runs their recipes or merges code automatically.

Run `sh tests/session.sh` as a non-root user and `python3 -B -m unittest discover -s tests` for the launcher and synchronization checks. To refresh locally, authenticate GitHub CLI and run `python3 scripts/sync-upstreams.py`.
