# Alpengleam

Alpengleam runs **Steam Game Mode** on [Alpenglow](https://github.com/softwarecorporation/alpenglow). It is an experimental x86_64 system with two sessions: Valve's fullscreen Steam client in Gamescope and a Desktop shell. The OS is Alpenglow, independent of Valve's SteamOS distribution.

On first boot, choose **Install Steam** to download the [community Steam package](https://flathub.org/apps/com.valvesoftware.Steam) and its runtime from Flathub. Steam downloads its own updates. The host uses musl. The glibc libraries Steam needs stay in the downloaded runtime. Choose **Desktop** to skip the download and open a shell.

![First boot of the writable QEMU disk with Install Steam selected and Desktop available](docs/screenshots/setup.png)

Steam opens in Game Mode after the download. Boot the same writable disk to start Steam automatically next time.

![Valve's fullscreen Steam sign-in screen in QEMU with the QR code covered](docs/screenshots/steam.png)

You can open Desktop without signing in. Press **Ctrl+1** to open the Steam menu, then choose **Power → Switch to Desktop → Confirm**.

![Steam's Power menu showing Switch to Desktop](docs/screenshots/power.png)
![Steam asking for confirmation before switching to Desktop](docs/screenshots/confirm.png)

These captures show Valve's client in QEMU. The sign-in image hides the QR code, and the dialog images show just the menus. No Steam account was used.

Desktop opens a fullscreen `foot` terminal for the regular `alpenglow` user. Run `alpengleam steam` to start Steam again. Switching back returns to that prompt.

![After the Steam switch, id -u prints 770 at the Alpengleam Desktop prompt](docs/screenshots/desktop.png)

![LBreakoutHD level 1 filling the 1280 by 720 QEMU display](docs/screenshots/fullscreen.png)

The QEMU game capture shows [LBreakoutHD](https://lgames.sourceforge.io/LBreakoutHD/) 1.2.2 running directly on Wayland with software rendering. It tests fullscreen and keyboard input separately from Steam. The image does not include this game.

## Run Steam in QEMU

Use `alpengleam-x86_64.qcow2` to **keep Steam between boots**. The disk includes a 16 GiB state partition. Download the disk and `SHA256SUMS` from the same [release](https://github.com/softwarecorporation/alpengleam/releases). Version 0.1.29 and earlier start in a shell and have no bootable QEMU disk.

Verify the download and make a writable copy once. Keep `play.qcow2` private. It stores your downloads and any Steam account data.

```sh
umask 077
sha256sum alpengleam-x86_64.qcow2 | grep -Fx -f SHA256SUMS &&
  cp -n alpengleam-x86_64.qcow2 play.qcow2
```

If the command prints no matching checksum, stop and check the download. Otherwise, on x86_64 Linux with access to `/dev/kvm`, start QEMU with:

```sh
qemu-system-x86_64 -machine q35 -accel kvm -cpu host -m 6144 -smp 4 -nodefaults \
  -device virtio-gpu-pci,xres=1280,yres=720 -device virtio-keyboard-pci -device virtio-tablet-pci \
  -nic user,model=e1000e,ipv6=off -serial null -monitor none -full-screen \
  -drive file=play.qcow2,if=virtio,format=qcow2
```

For a 1280×800 handheld display, change `yres=720` to `yres=800`. Alpengleam reads the guest display size each time it starts Steam. The `-full-screen` option controls the QEMU window on the host.

Press **Enter** to install Steam or **Esc** for Desktop. You can also click either button. The command above connects a keyboard and pointer only. To use the D-pad, **A**, and **B**, you must first pass a compatible gamepad through to the VM.

To cancel a download, press **Esc** once. Press it again to open Desktop. If the download fails, check your connection and free space, then choose **Retry**. The installer log is at `$XDG_RUNTIME_DIR/steam-setup.log`.

For sound on a Linux host with PulseAudio or PipeWire's PulseAudio service, add `-audiodev pa,id=sound -device intel-hda -device hda-output,audiodev=sound`. Check `qemu-system-x86_64 -audiodev help` for the `pa` backend. This adds playback without exposing a microphone. Without a virtual sound card, Steam still opens, but the VM is silent.

Without KVM, replace `-accel kvm -cpu host` with `-accel tcg -cpu max`. Emulation is slower. Omit `-full-screen` for a window. Gamescope uses its SDL backend and software Vulkan on QEMU's 2D virtual GPU. This is useful for testing the interface, not for demanding games. On hardware with Vulkan DRM support it uses the Wayland backend. Supply firmware for your own GPU.

## Try the live ISO without writing to a disk

The live ISO ignores attached state disks. It keeps downloads in RAM and loses them on restart. To try the setup screen and Desktop offline, verify `alpengleam-x86_64.iso` against `SHA256SUMS`. In the QEMU command, replace the last two lines with:

```sh
  -nic none -serial null -monitor none -full-screen \
  -boot d -cdrom alpengleam-x86_64.iso
```

To boot the kernel directly instead of using the ISO, download `vmlinuz`, `initramfs.cpio.lz4`, and `SHA256SUMS` from the same release. Verify both files:

```sh
sha256sum vmlinuz | grep -Fx -f SHA256SUMS &&
  sha256sum initramfs.cpio.lz4 | grep -Fx -f SHA256SUMS &&
  echo 'Both files verified'
```

Continue only if you see `Both files verified`. Use `-machine q35,sata=off` and replace the `-boot` line with `-kernel vmlinuz -initrd initramfs.cpio.lz4 -append 'console=ttyS0,115200 alpenglow.live=1 init=/init quiet pci=lastbus=0'`. Use the PCI limit only for this single-bus VM. To force Desktop, append `alpengleam.session=desktop` inside the quotes. Run `alpengleam --check steam` there to check the installed runtime and display.

## Build and test locally

Use x86_64 Linux with Docker, Git, Zig 0.16.0, Python 3 with Pillow, cpio, LZ4, Zstd, a C compiler, Make, curl, gdisk, mtools, xorriso, QEMU, qemu-img, OVMF, Tesseract with English data, iproute2, and util-linux. Start in this repository with neither sibling checkout present.

```sh
git clone https://github.com/softwarecorporation/alpenglow ../alpenglow
git -C ../alpenglow checkout --detach "$(python3 -c 'import json; print(json.load(open("upstream.json"))["softwarecorporation/alpenglow"]["sha"])')"
git clone --depth 1 https://github.com/softwarecorporation/alpenglowed ../alpenglowed
ALPENGLOW_EDITION=desktop GRAPHICS_BACKEND=hardware KERNEL_BUILD=1 BUILD_ONLY=1 sh ../alpenglow/scripts/boot-native.sh
sh scripts/compose.sh ../alpenglow
sh scripts/live-iso.sh
docker run --rm -v "$PWD/tests:/tests:ro" alpine:3.24 sh /tests/qemu-fixtures.sh > build/test.tar
sudo unshare --net -- runuser -u "$(id -un)" -- python3 -B tests/qemu.py ../alpenglow
```

The last command creates an empty network namespace, then runs QEMU as your regular user. The virtual Ethernet adapter can receive a DHCP lease from QEMU without reaching the host network or the internet.

The test boots the ISO at 1280×720 under BIOS and 1280×800 under UEFI. It checks the visible setup screen, recovery from an offline installation, and keyboard input in Desktop. Neither live boot may mount the attached state disk.

Next, the test boots the kernel and initramfs directly with a disposable copy of the QEMU disk. The desktop user installs a signed test app and runs `vkcube` through both Wayland and Xwayland with software Vulkan.

After a UEFI boot from the QEMU disk, the test app runs Steam's 32-bit futex call, starts a nested sandbox, exercises an NT semaphore, and presses and releases a virtual gamepad button. It reads the X11 keyboard layout, checks that it cannot read raw keyboard events, plays a 1 kHz tone, then calls the SteamOS session selector.

The test types into the new shell, checks the user ID, plays LBreakoutHD fullscreen, and checks a DHCP lease on an isolated virtual Ethernet adapter. It checks the recording from the emulated Intel HDA device for the tone and saves captures in `build/screens/`. The release excludes the test app, signing key, and game.

The signed test app checks the switch protocol only. To test Valve's client, run `python3 -Bu tests/steam-client.py ../alpenglow` with KVM and internet access. The test installs Steam on a disposable copy of the disk at 1280×800 and reboots at 1280×720. It checks that Game Mode fills both displays and starts automatically on the second boot. It then uses Steam's Power menu to switch to Desktop and types `id -u` into the shell. It does not sign in or use your host Steam files.

To compare boot time, idle interrupts, and wake latency using the same guest, run `python3 ../alpenglow/scripts/bench-kernel.py build/vmlinuz build/initramfs.cpio.lz4 --graphics`. Add `--accel kvm` if you have access to `/dev/kvm`. Keep KVM and software emulation results separate.

For a local shell-only build, use `WITH_FLATPAK=0 sh scripts/compose.sh ../alpenglow` and skip the Steam and Flatpak tests.

## Review upstream changes

At 06:27 UTC daily, [Review upstream pins](../../actions/workflows/upstreams.yml) compares the newest published Alpenglow release (including prereleases) and the default branches of Bazzite, CachyOS packages, Linux and Proton with `upstream.json`. When revisions change, the job posts comparisons in its summary and refreshes `automation/upstream-pins`. Review that branch against `main` before merging. Keep local adaptations on separate branches.

Only the Alpenglow pin selects build input. Bazzite and CachyOS are design and patch references. Review their changes and licenses before porting them; the job never runs their recipes or merges code automatically.

Run `sh tests/session.sh` as a non-root user and `python3 -B -m unittest discover -s tests` for the launcher and synchronization checks. To refresh locally, authenticate GitHub CLI and run `python3 scripts/sync-upstreams.py`.
