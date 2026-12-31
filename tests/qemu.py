"""Boot the release files offline. Exercise the display, not the serial root shell."""

import json
from pathlib import Path
import runpy
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time


def type_keys(work, text, reply):
    codes = {" ": "spc", "/": "slash", "-": "minus", ">": "shift+dot", "\n": "ret"}
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(10)
        sock.connect(str(work / "qmp.sock"))
        with sock.makefile("rb") as stream:
            if "QMP" not in reply(stream):
                raise RuntimeError("Missing QMP greeting")
            sock.sendall(b'{"execute":"qmp_capabilities"}\n')
            if "return" not in reply(stream):
                raise RuntimeError("QMP negotiation failed")
            for char in text:
                keys = [{"type": "qcode", "data": key} for key in codes.get(char, char).split("+")]
                event = {"execute": "send-key", "arguments": {"keys": keys, "hold-time": 45}}
                sock.sendall(json.dumps(event).encode() + b"\n")
                if "return" not in reply(stream):
                    raise RuntimeError("QEMU rejected a keystroke")
                time.sleep(0.14)


def verify(console, work, desktop, media, screens, password):
    reply = desktop["qmp_reply"]
    console.expect(b"login:", "boot", 180, reject=b"Kernel panic")
    if media == "direct":
        console.send("root")
        console.authenticate(password)
    else:
        password = console.first_login()
    console.command("grep -qx 0-3 /sys/devices/system/cpu/online && "
                    "cage -v | grep -Fq '0.3.1' && test -x /usr/bin/flatpak",
                    "four CPUs and gaming runtime")
    console.command("for i in $(/bin/busybox seq 1 60); do /bin/busybox pidof foot && break; "
                    "sleep 1; done; /bin/busybox pidof foot && sleep 2", "desktop startup")
    if media in ("BIOS", "UEFI"):
        type_keys(work, "id -u > /tmp/typed\n", reply)
        console.command("sleep 1; grep -qx 770 /tmp/typed && grep -qw alpenglow.live=1 /proc/cmdline "
                        "&& ! grep -q ' /state ' /proc/mounts", "live shell")
        print(f"PASS: {media} ISO opened an interactive desktop as UID 770", flush=True)
        return

    # A signed local app calls the real selector through the sandbox. No Steam
    # account, network, writable host share or change to the release pair.
    console.command("grep -q ' /state bcachefs rw' /proc/mounts && "
                    "grep -q ' /var/lib/alpenglow ' /proc/mounts", "persistent desktop")
    if media == "install":
        console.command("/bin/busybox tar -xf /dev/vda -C /tmp test.gpg repo", "read signed fixture")
        # Run before adding any game libraries, using only the image's own Vulkan stack.
        console.command("/bin/busybox tar -xf /dev/vda -C /usr/bin vkcube", "read Vulkan client")
        install = r"""set -eu
exec > /tmp/fixture.log 2>&1
trap 'echo "$?" > /tmp/install-status' EXIT
flatpak --user remote-add --gpg-import=/tmp/test.gpg offline file:///tmp/repo
flatpak --user install -y --noninteractive offline org.alpengleam.Switch
WAYLAND_DEBUG=client vkcube --wsi wayland --width 400 --height 300 --c 60 2>/tmp/cube.log
test "$(grep -c 'wl_surface.*attach(.*wl_buffer' /tmp/cube.log)" -ge 60
vkcube --wsi xcb --width 400 --height 300 --c 60
id -u > "$HOME/installed"
"""
        console.command("printf '%s\\n' " + shlex.quote(install) + " > /tmp/install", "prepare install")
        type_keys(work, "sh /tmp/install\n", reply)
        console.command("for i in $(/bin/busybox seq 1 150); do test -s /tmp/install-status "
                        "&& break; sleep 1; done; grep -qx 0 /tmp/install-status "
                        "&& grep -qx 770 /var/lib/alpenglow/files/installed",
                        "signed Flatpak install and Wayland and X11 Vulkan rendering as UID 770", 180)
        print("PASS: vkcube rendered with software Vulkan through Wayland and Xwayland", flush=True)
        return password

    launch = r"""set -eu
exec > /tmp/fixture.log 2>&1
test "$(id -u)" = 770
test "$ALPENGLEAM_DESKTOP" = 1
alpengleam --check desktop
if alpengleam --check steam; then exit 1; fi
grep -qx 770 "$HOME/installed"
runtime=$(flatpak --user info --show-runtime org.alpengleam.Switch)
flatpak --user info "runtime/$runtime"
id -u > /tmp/first
cd "$HOME"
unset ALPENGLEAM_DESKTOP
exec alpengleam-session --report-switch flatpak --user run --filesystem=/opt/alpengleam:ro \
    --talk-name=com.steampowered.SteamOSManager1 \
    --env=PATH=/opt/alpengleam:/app/bin:/app/utils/bin:/usr/bin org.alpengleam.Switch 3> /tmp/session-result"""
    console.command("printf '%s\\n' " + shlex.quote(launch) + " > /tmp/launch", "prepare switch")
    type_keys(work, "cd /tmp\nsh launch\n", reply)
    console.command("for i in $(/bin/busybox seq 1 60); do test -s /tmp/first && break; "
                    "sleep 1; done; grep -qx 770 /tmp/first", "saved app, runtime and user file after reboot")
    print("PASS: user data and the signed Flatpak survived reboot without its installation source", flush=True)
    console.command("for i in $(/bin/busybox seq 1 30); do "
                    "test $(/bin/busybox pidof foot | wc -w) = 2 && break; sleep 1; done; "
                    "test $(/bin/busybox pidof foot | wc -w) = 2 && sleep 2", "Switch to Desktop")
    console.command("grep -qx desktop /tmp/session-result", "Desktop switch instead of Steam startup failure")
    console.command("grep -Fxq 'Sandboxed i386 execution passed' /tmp/fixture.log", "32-bit client in Flatpak")
    print("PASS: a static 32-bit x86 client ran inside Flatpak as UID 770", flush=True)
    console.command("grep -Fxq 'NTSYNC and virtual gamepad passed' /tmp/fixture.log", "game devices in Flatpak")
    print("PASS: sandboxed user exercised NTSYNC and gamepad press/release without keyboard access", flush=True)
    console.command("grep -Fxq 'Sandboxed X11 keymap passed' /tmp/fixture.log", "X11 inside Flatpak")
    print("PASS: sandboxed client read the Xwayland keyboard map", flush=True)
    # The first terminal is still waiting in /tmp. Only the new one is in HOME.
    type_keys(work, "id -u > switched\n", reply)
    console.command("sleep 1; grep -qx 770 /var/lib/alpenglow/files/switched && test ! -e /tmp/switched",
                    "keyboard input in switched shell")
    console.command("test -s /tmp/fixture.log && ! grep -qi 'failed to instantiate compose table' /tmp/fixture.log",
                    "dead key support in switched shell")
    desktop["screendump"](work)
    shutil.copyfile(work / "screen.ppm", screens / "switched.ppm")
    print("PASS: signed Flatpak requested Desktop and the new shell accepted input as UID 770", flush=True)

    # Exercise the same fullscreen negotiation that returned a 1×1 buffer on
    # Cage 0.3.0. The temporary game files disappear with the guest's RAM.
    console.command("/bin/busybox tar -xf /dev/vda -C /tmp game", "read game fixture")
    console.command('cp /tmp/game/lbreakouthd /usr/bin/ && cp -R /tmp/game/data /usr/share/lbreakouthd '
                    '&& cp -R /tmp/game/scores /var/lbreakouthd && for f in /tmp/game/lib/*; do '
                    'test -e "/usr/lib/${f##*/}" || cp "$f" /usr/lib/ || exit 1; done', "game fixture")
    game = ('mkdir -p .lbreakouthd/levels .lbreakouthd/themes && '
            'SDL_VIDEODRIVER=wayland SDL_AUDIODRIVER=dummy SDL_RENDER_DRIVER=software '
            'WAYLAND_DEBUG=client lbreakouthd >/tmp/game.log 2>/tmp/wayland.log')
    console.command("printf '%s\\n' " + shlex.quote(game) + " > /tmp/play", "prepare game")
    type_keys(work, "sh /tmp/play\n", reply)
    # Mesa can submit frames before the application dispatches keyboard events.
    console.command("for i in $(/bin/busybox seq 1 80); do "
                    "grep -q 'wl_keyboard.*enter' /tmp/wayland.log && break; sleep 1; done; "
                    "grep -q 'wl_keyboard.*enter' /tmp/wayland.log", "game keyboard focus", 100)
    console.command("grep -q 'set_fullscreen' /tmp/wayland.log", "game fullscreen request")
    console.command("grep -q 'create_buffer.* 1280, 720,' /tmp/wayland.log", "1280×720 game buffer")
    # Level loading can stall event dispatch for several seconds under TCG.
    # Wait for each key release, then require new frames after launching the ball.
    for index, key in enumerate("\n\n\n\n ", 1):
        time.sleep(3)
        type_keys(work, key, reply)
        code, count = (28, index) if key == "\n" else (57, 1)
        received = f"test $(grep -c 'wl_keyboard.*key(.* {code}, 0)' /tmp/wayland.log) -ge {count}"
        console.command(f"for i in $(/bin/busybox seq 1 45); do {received} && break; sleep 1; done; {received}",
                        f"game key {code} release {count}")
    console.command("grep -q 'wl_keyboard.*key(.* 57, 1)' /tmp/wayland.log", "Space key in game")
    console.command("start=$(grep -c 'wl_surface.*attach' /tmp/wayland.log); "
                    "for i in $(/bin/busybox seq 1 60); do "
                    "frames=$(grep -c 'wl_surface.*attach' /tmp/wayland.log); "
                    "test $frames -gt $((start + 30)) && break; sleep 1; done; "
                    "test $frames -gt $((start + 30))", "continued rendering after Space")
    print("PASS: LBreakoutHD rendered fullscreen at 1280×720 and received keyboard input", flush=True)
    console.command("grep -Fxq 'DRIVER=e1000e' /sys/class/net/eth0/device/uevent && "
                    "grep -qx 2 /proc/sys/net/ipv4/conf/all/rp_filter", "Ethernet driver and reverse-path filtering")
    console.command("/bin/busybox ifconfig eth0 | grep -Fq 'inet addr:10.0.2.15 ' && "
                    "/bin/busybox route -n | grep -Eq '^0[.]0[.]0[.]0 +10[.]0[.]2[.]2 ' && "
                    "! /bin/busybox route -n | grep -qw 32760 && "
                    "grep -Fxq 'nameserver 10.0.2.3' /etc/resolv.conf", "isolated wired DHCP and resolver")
    print("PASS: emulated Intel Ethernet acquired an address, gateway and DNS with filtering enabled", flush=True)


def main():
    # Restricted SLIRP omits the router and DNS options. Isolate the whole test
    # in an empty network namespace so the guest can receive a complete lease.
    links = json.loads(subprocess.check_output(["ip", "-j", "link", "show"]))
    if [link["ifname"] for link in links] != ["lo"] or "UP" in links[0]["flags"]:
        raise SystemExit("Run the QEMU test in a fresh unshare --net namespace")
    scripts = Path(sys.argv[1]) / "scripts"
    acceptance = runpy.run_path(str(scripts / "test-release-image-acceptance.py"))
    desktop = runpy.run_path(str(scripts / "test-release-desktop-boot.py"))
    build = Path(__file__).resolve().parents[1] / "build"
    screens = build / "screens"
    screens.mkdir(exist_ok=True)
    args = ["qemu-system-x86_64", "-accel", "tcg",
            "-m", "4096", "-smp", "4", "-nodefaults", "-no-reboot",
            "-device", "virtio-keyboard-pci", "-device", "virtio-tablet-pci",
            "-display", "none", "-monitor", "none",
            "-serial", "unix:serial.sock,server=on,wait=off", "-qmp", "unix:qmp.sock,server=on,wait=off"]
    with tempfile.TemporaryDirectory(dir="/tmp") as directory:
        # Only the disposable, sparsely expanded image ever receives writes.
        state = Path(directory) / "state.img"
        subprocess.run(["sha256sum", "-c", "-"], cwd=build, check=True,
                       input=b"b7916fb24ea9b81026dc45b15cdf1c1a75c571a502d7d6797aea07bd67af7ef9  state.img.zst\n")
        subprocess.run(["zstd", "-dq", "--sparse", build / "state.img.zst", "-o", state], check=True)
        password = None
        for media in ("BIOS", "UEFI", "install", "direct"):
            work = Path(directory) / media
            work.mkdir()
            machine = desktop["machine"]("x86_64", work) if media == "UEFI" else ["-machine", "q35", "-cpu", "max"]
            # Cover both a handheld's 16:10 panel and a 16:9 monitor.
            height = 800 if media == "UEFI" else 720
            machine += ["-device", f"virtio-gpu-pci,xres=1280,yres={height}"]
            if media in ("install", "direct"):
                options = "console=ttyS0,115200 alpenglow.state=LABEL=alpenglow-state init=/init quiet"
                if media == "install":
                    options += " alpengleam.session=desktop"
                boot = ["-drive", f"file={build / 'test.tar'},if=virtio,format=raw,readonly=on",
                        "-drive", f"file={state},if=virtio,format=raw",
                        "-kernel", str(build / "vmlinuz"), "-initrd", str(build / "initramfs.cpio.lz4"),
                        "-append", options]
            else:
                boot = ["-boot", "d", "-cdrom", str(build / "alpengleam-x86_64.iso"),
                        "-drive", f"file={state},if=virtio,format=raw,snapshot=on"]
            # SLIRP serves DHCP locally. Forbid guest access to the host and the Internet.
            boot += ["-nic", "user,model=e1000e" if media == "direct" else "none"]
            print(f"Booting {media}", flush=True)
            proc = subprocess.Popen(args + machine + boot, cwd=work)
            try:
                console = acceptance["Console"](proc, work / "serial.sock")
                try:
                    password = verify(console, work, desktop, media, screens, password)
                    if media == "install":
                        console.send("/bin/busybox sync; /bin/busybox reboot -f")
                        if proc.wait(timeout=120) != 0:
                            raise RuntimeError("guest reboot failed")
                        continue
                    desktop["screendump"](work)
                    shutil.copyfile(work / "screen.ppm", screens / f"{media}.ppm")
                    with (work / "screen.ppm").open("rb") as frame:
                        if frame.readline() != b"P6\n" or frame.readline().split() != [b"1280", str(height).encode()]:
                            raise RuntimeError(f"{media} did not use the 1280×{height} output")
                except RuntimeError:
                    # Never dump the serial transcript: it includes password setup.
                    if media in ("install", "direct") and proc.poll() is None:
                        try:
                            desktop["screendump"](work)
                            shutil.copyfile(work / "screen.ppm", screens / "failure.ppm")
                            console.send("echo START-LOG; tail -n 25 /tmp/fixture.log /tmp/game.log /tmp/cube.log; "
                                         "grep -c 'wl_surface.*attach(.*wl_buffer' /tmp/cube.log; "
                                         "ls -l /dev/ntsync /dev/uinput /dev/input/; "
                                         "/bin/busybox ifconfig eth0; /bin/busybox route -n; "
                                         "cat /etc/resolv.conf /proc/sys/net/ipv4/conf/all/rp_filter; "
                                         "grep -E 'wl_output.*mode|xdg_toplevel.*(full|configure)|create_buffer|wl_keyboard' "
                                         "/tmp/wayland.log | tail -n 40; echo END-LOG")
                            console.expect(rb"\nSTART-LOG\r?\n", "fixture log start", 5)
                            log = console.expect(rb"\nEND-LOG\r?\n", "fixture log end", 10)
                            print(log.decode(errors="replace"))
                        except (RuntimeError, OSError):
                            print("No fixture log available.")
                    raise
                finally:
                    console.close()
            finally:
                acceptance["stop"](proc)


if __name__ == "__main__":
    main()
