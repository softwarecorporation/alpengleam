# Alpengleam

Alpengleam is an experimental x86_64 gaming build of [Alpenglow](https://github.com/softwarecorporation/alpenglow). It has two sessions:

- Steam opens the SteamOS-style gamepad interface in Gamescope. **Switch to Desktop** opens a fullscreen shell. If you started Steam from that shell, you return to the same prompt.
- Desktop opens a fullscreen `foot` terminal as the regular `alpenglow` user. There is no desktop launcher or window switcher.

The host uses musl. The release includes Flatpak, but you install Steam and its runtime separately. On first boot or without a compatible GPU, you get Desktop.

![Alpengleam Desktop shell in QEMU](docs/screenshots/desktop.png)

![LBreakoutHD level 1 filling the 1280 by 720 QEMU display](docs/screenshots/fullscreen.png)

Both captures are from QEMU. The fullscreen test used [LBreakoutHD](https://lgames.sourceforge.io/LBreakoutHD/) 1.2.2 on a disposable copy with software rendering. The game is not bundled. This test covers Wayland fullscreen and keyboard input. It does not test the Steam client or physical GPU acceleration.

## Boot in QEMU

Download `alpengleam-x86_64.iso` and `SHA256SUMS` from the same [release](https://github.com/softwarecorporation/alpengleam/releases). In the download directory, verify the ISO and boot it with QEMU:

```sh
sha256sum -c --ignore-missing SHA256SUMS
qemu-system-x86_64 -machine q35 -cpu max -m 4096 -smp 4 -nodefaults \
  -device virtio-gpu-pci,xres=1280,yres=720 -device virtio-keyboard-pci -device virtio-tablet-pci \
  -nic none -serial stdio -monitor none -no-reboot \
  -boot d -cdrom alpengleam-x86_64.iso
```

Type in the QEMU window. The host terminal shows the separate serial login. This VM has no network, persistent disk, or Vulkan DRM device. Closing QEMU discards its files. Alpengleam does not include an installer.

On x86_64 Linux with access to `/dev/kvm`, replace `-cpu max` with `-accel kvm -cpu host`. To skip the boot menu and empty SATA ports, download `vmlinuz` and `initramfs.cpio.lz4` from the same release and verify them against `SHA256SUMS`. For the single-bus VM above, change `-machine q35` to `-machine q35,sata=off` and replace the last line with:

```sh
  -kernel vmlinuz -initrd initramfs.cpio.lz4 \
  -append 'console=ttyS0,115200 alpenglow.live=1 init=/init quiet pci=lastbus=0'
```

Keep normal SATA and PCI discovery for the ISO, physical hardware, or other machine layouts.

To keep files between boots, attach a dedicated Alpenglow state disk with a bcachefs volume labeled `alpenglow-state`. Replace `alpenglow.live=1` with `alpenglow.state=LABEL=alpenglow-state`. The live flag skips the state disk even when you attach one. Use a separate disk for testing because the guest writes to it.

## Set up Steam

Use a machine with networking, persistent storage, GPU firmware, and a Vulkan driver that exposes `VK_EXT_physical_device_drm`. Supply firmware for your own board. In the Desktop shell, run:

```sh
flatpak --user remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak --user install flathub com.valvesoftware.Steam
alpengleam --check steam
alpengleam steam
```

The launcher checks the installation, runtime, session bus, and GPU before starting Steam. If the game session fails at boot, Alpengleam opens Desktop. Run `alpengleam steam` there to see the error. To force Desktop at boot, append `alpengleam.session=desktop` to the kernel command line.

## Build and test locally

Use x86_64 Linux with Docker, Git, Zig 0.16.0, Python 3, cpio, LZ4, Zstd, a C compiler, Make, curl, xorriso, QEMU, OVMF, iproute2 and util-linux. Start in this repository with neither sibling checkout present.

```sh
git clone https://github.com/softwarecorporation/alpenglow ../alpenglow
git -C ../alpenglow checkout --detach "$(python3 -c 'import json; print(json.load(open("upstream.json"))["softwarecorporation/alpenglow"]["sha"])')"
git clone --depth 1 https://github.com/softwarecorporation/alpenglowed ../alpenglowed
ALPENGLOW_EDITION=desktop GRAPHICS_BACKEND=hardware KERNEL_BUILD=1 BUILD_ONLY=1 sh ../alpenglow/scripts/boot-native.sh
WITH_FLATPAK=1 sh scripts/compose.sh ../alpenglow
sh scripts/live-iso.sh
docker run --rm -v "$PWD/tests:/tests:ro" alpine:3.24 sh /tests/qemu-fixtures.sh > build/test.tar
curl -fsSL --retry 3 -o build/state.img.zst https://github.com/softwarecorporation/alpenglow/releases/download/v0.1.960/alpenglow-v0.1.960-potato-x86_64.img.zst
sudo unshare --net -- runuser -u "$(id -un)" -- python3 -B tests/qemu.py ../alpenglow
```

The last command creates an empty network namespace, then runs QEMU as your regular user. The virtual Ethernet adapter can receive a DHCP lease from QEMU without reaching the host network or the internet.

The QEMU test boots the ISO at 1280×720 under BIOS and 1280×800 under UEFI. It checks the display size, types into each shell and verifies that neither boot mounts the attached state disk.

Next, the test boots the kernel and initramfs directly with a disposable copy of the Alpenglow state partition. The desktop user installs a signed test app and runs `vkcube` through both Wayland and Xwayland with software Vulkan.

After reboot, the Flatpak app runs a static 32-bit x86 program, exercises a kernel NT semaphore and presses and releases a virtual gamepad button. It reads the X11 keyboard layout, checks that it cannot read raw keyboard events, then calls the SteamOS session selector. The test types into the new shell, checks the user ID, plays LBreakoutHD fullscreen, and checks a DHCP lease on an isolated virtual Ethernet adapter. It saves the captures in `build/screens/`. The release excludes the test app, signing key, state disk, and game.

To compare boot time, idle interrupts, and wake latency using the same guest, run `python3 ../alpenglow/scripts/bench-kernel.py build/vmlinuz build/initramfs.cpio.lz4 --graphics`. Add `--accel kvm` if you have access to `/dev/kvm`. Keep KVM and software emulation results separate.

For a local shell-only build, omit `WITH_FLATPAK=1` and skip the Flatpak test.

## Review upstream changes

At 06:27 UTC daily, [Review upstream pins](../../actions/workflows/upstreams.yml) compares the newest published Alpenglow release (including prereleases) and the default branches of Bazzite, CachyOS packages, Linux and Proton with `upstream.json`. When revisions change, the job posts comparisons in its summary and refreshes `automation/upstream-pins`. Review that branch against `main` before merging. Keep local adaptations on separate branches.

Only the Alpenglow pin selects build input. Bazzite and CachyOS are design and patch references. Review their changes and licenses before porting them; the job never runs their recipes or merges code automatically.

Run `sh tests/session.sh` as a non-root user and `python3 -B -m unittest discover -s tests` for the launcher and synchronization checks. To refresh locally, authenticate GitHub CLI and run `python3 scripts/sync-upstreams.py`.
