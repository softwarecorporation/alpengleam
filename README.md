# Alpengleam

An experimental x86_64 gaming build of [Alpenglow](https://github.com/softwarecorporation/alpenglow). It adds Gamescope, Xwayland, the Radeon Vulkan driver and Mesa's Lavapipe software renderer to a copy of the musl desktop. Alpenglow Fast and the original desktop stay unchanged.

## Build a kernel and initramfs

Use a fresh x86_64 Linux build directory with Docker, Git, Zig 0.16.0, Python 3, cpio and zstd. From this repository, with neither sibling checkout present:

```sh
git clone https://github.com/softwarecorporation/alpenglow ../alpenglow
git -C ../alpenglow checkout --detach "$(python3 -c 'import json; print(json.load(open("upstream.json"))["softwarecorporation/alpenglow"]["sha"])')"
git clone --depth 1 https://github.com/softwarecorporation/alpenglowed ../alpenglowed
ALPENGLOW_EDITION=desktop GRAPHICS_BACKEND=hardware KERNEL_BUILD=1 BUILD_ONLY=1 sh ../alpenglow/scripts/boot-native.sh
sh scripts/compose.sh ../alpenglow
```

The build checks the final filesystem against Alpenglow's desktop requirements, including the ban on glibc. The Alpenglow revision is pinned. The sibling compositor and Alpine 3.24 packages follow their current versions.

## Boot in QEMU

Use your local build or extract the `alpengleam-x86_64` artifact from a trusted [test build](https://github.com/softwarecorporation/alpengleam/actions/workflows/build.yml) into `build/`. GitHub keeps these artifacts for one day.

```sh
qemu-system-x86_64 -machine q35 -cpu max -m 4096 -smp 2 -nodefaults \
  -device virtio-gpu-pci -device virtio-keyboard-pci -device virtio-tablet-pci \
  -nic none -serial stdio -monitor none -no-reboot \
  -kernel build/vmlinuz -initrd build/initramfs.cpio.zst \
  -append 'console=ttyS0,115200 alpenglow.live=1 init=/init quiet'
```

The desktop opens in the QEMU window. The serial console stays in your terminal. This VM has no network or persistent disk. For physical hardware, you need a kernel with the right GPU driver and firmware. There is no Alpengleam installer.

## Start a session

From a regular user's Wayland session, run `alpengleam --check --native PROGRAM` and then `alpengleam --native PROGRAM` with an installed musl-compatible game. The launcher uses Gamescope when it finds an accessible render node and a Vulkan driver that reports `VK_EXT_physical_device_drm`. Otherwise, it starts the program directly. That path needs a Wayland-native app. Lavapipe lets the desktop run in a VM without GPU acceleration.

Steam mode requires Gamescope and a compatible GPU. Install Flatpak, `com.valvesoftware.Steam` and its runtime separately, then run `alpengleam --check` and `alpengleam`. The launcher requests gamepad mode. This build includes no Flatpak, Steam, Proton or glibc runtime. The check does not render a frame. Steam and physical GPU play are unverified.

## Review upstream changes

At 06:27 UTC daily, [Review upstream pins](../../actions/workflows/upstreams.yml) compares the newest published Alpenglow release (including prereleases) and the default branches of Bazzite, CachyOS packages, Linux and Proton with `upstream.json`. When revisions change, the job posts comparisons in its summary and refreshes `automation/upstream-pins`. Review that branch against `main` before merging. Keep local adaptations on separate branches.

Only the Alpenglow pin selects build input. Bazzite and CachyOS are design and patch references. Review their changes and licenses before porting them; the job never runs their recipes or merges code automatically.

Run `sh tests/session.sh` as a non-root user and `python3 -B -m unittest discover -s tests` for the launcher and synchronization checks. To refresh locally, authenticate GitHub CLI and run `python3 scripts/sync-upstreams.py`.
