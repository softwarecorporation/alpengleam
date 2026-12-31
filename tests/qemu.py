"""Boot the release pair offline. Exercise the display, not the serial root shell."""

import json
from pathlib import Path
import runpy
import secrets
import shlex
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


def verify(console, work, reply):
    password = "Ag!" + secrets.token_urlsafe(24)
    console.expect(b"login:", "boot", 180, reject=b"Kernel panic")
    console.send("root")
    for prompt in (b"new password:", b"retype password:", b"password:"):
        console.expect(prompt, "first login")
        console.send(password)
    console.expect(rb"(?:^|\n)[^\r\n]*[#$] $", "serial authentication")
    console.command("grep -qx 0-3 /sys/devices/system/cpu/online && "
                    "cage -v | grep -Fq '0.3.1' && test -x /usr/bin/flatpak",
                    "four CPUs and gaming runtime")
    console.command("for i in $(/bin/busybox seq 1 60); do /bin/busybox pidof foot && break; "
                    "sleep 1; done; /bin/busybox pidof foot && sleep 2", "desktop startup")

    # With no Steam installation, boot must reach a usable shell. Run the real
    # selector as its own session leader, as if launched directly at login.
    launch = """set -eu
test "$(id -u)" = 770
test "$ALPENGLEAM_DESKTOP" = 1
alpengleam --check desktop
if alpengleam --check steam; then exit 1; fi
id -u > /tmp/first
cd "$HOME"
unset ALPENGLEAM_DESKTOP
exec alpengleam-session steamos-session-select desktop"""
    console.command("printf '%s\\n' " + shlex.quote(launch) + " > /tmp/launch", "prepare switch")
    type_keys(work, "cd /tmp\nsh launch\n", reply)
    console.command("for i in $(/bin/busybox seq 1 30); do "
                    "test -s /tmp/first && test $(/bin/busybox pidof foot | wc -w) = 2 && break; "
                    "sleep 1; done; grep -qx 770 /tmp/first && "
                    "test $(/bin/busybox pidof foot | wc -w) = 2 && sleep 2", "Switch to Desktop")
    # The first terminal is still waiting in /tmp. Only the new one is in HOME.
    type_keys(work, "id -u > switched\n", reply)
    console.command("sleep 1; grep -qx 770 /var/lib/alpenglow/files/switched && test ! -e /tmp/switched",
                    "keyboard input in switched shell")
    print("PASS: boot, fallback, SteamOS desktop request and keyboard input as UID 770")


def main():
    scripts = Path(sys.argv[1]) / "scripts"
    acceptance = runpy.run_path(str(scripts / "test-release-image-acceptance.py"))
    desktop = runpy.run_path(str(scripts / "test-release-desktop-boot.py"))
    build = Path(__file__).resolve().parents[1] / "build"
    args = ["qemu-system-x86_64", "-machine", "q35", "-accel", "tcg", "-cpu", "max",
            "-m", "4096", "-smp", "4", "-nodefaults", "-no-reboot", "-nic", "none",
            "-device", "virtio-gpu-pci,xres=1280,yres=720", "-device", "virtio-keyboard-pci",
            "-device", "virtio-tablet-pci", "-display", "none", "-monitor", "none",
            "-serial", "unix:serial.sock,server=on,wait=off", "-qmp", "unix:qmp.sock,server=on,wait=off",
            "-kernel", str(build / "vmlinuz"), "-initrd", str(build / "initramfs.cpio.lz4"),
            "-append", "console=ttyS0,115200 alpenglow.live=1 init=/init quiet"]
    with tempfile.TemporaryDirectory(dir="/tmp") as directory:
        work = Path(directory)
        proc = subprocess.Popen(args, cwd=work)
        try:
            console = acceptance["Console"](proc, work / "serial.sock")
            try:
                verify(console, work, desktop["qmp_reply"])
            finally:
                console.close()
        finally:
            acceptance["stop"](proc)


if __name__ == "__main__":
    main()
