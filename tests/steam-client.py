"""Opt-in KVM test. Use the real Steam client, a new disposable disk and no Steam account."""

from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import time

from PIL import Image

from qemu import qmp, type_keys, visible_setup


def screen(work, desktop):
    desktop["screendump"](work)
    data = subprocess.check_output(
        ["tesseract", "screen.ppm", "stdout", "-l", "eng", "--psm", "11", "tsv"],
        text=True, cwd=work, timeout=15, stderr=subprocess.DEVNULL,
    )
    words = []
    for line in data.splitlines()[1:]:
        row = line.split("\t")
        if len(row) == 12 and row[0] == "5":
            x, y, w, h = map(int, row[6:10])
            words.append((row[11].lower(), x + w // 2, y + h // 2))
    return words


def menu_item(work, desktop, label):
    # Click only a recognized Steam menu item. Never advance onboarding or sign in.
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        words = screen(work, desktop)
        for index, (word, x, y) in enumerate(words):
            if word != label.split()[0]:
                continue
            item = words[index:index + len(label.split())]
            if " ".join(w for w, _, _ in item) == label and all(abs(yy - y) < 15 for _, _, yy in item):
                return x, y
        time.sleep(1)
    raise RuntimeError(f"Steam menu did not show {label!r}")


def click(work, desktop, location):
    x, y = location
    move = [{"type": "abs", "data": {"axis": axis, "value": value}}
            for axis, value in (("x", x * 32767 // 1279), ("y", y * 32767 // 719))]
    events = [move] + [[{"type": "btn", "data": {"button": "left", "down": down}}] for down in (True, False)]
    for group in events:
        qmp(work, [{"execute": "input-send-event", "arguments": {"events": group}}], desktop["qmp_reply"])
        time.sleep(0.2)


def wait_for_steam(console, work, desktop, timeout):
    deadline = time.monotonic() + timeout
    last = None
    failures = ("installation failed", "couldn't start", "retry", "steam closed", "steam needs to be online", "fatal error")
    while time.monotonic() < deadline:
        words = " ".join(w for w, _, _ in screen(work, desktop)).replace("’", "'")
        # Report only known landmarks. No raw login screens, OCR text or serial transcripts.
        markers = [label for label in (*failures, "set up steam", "installing steam", "package", "updating steam",
                                       "downloading", "verifying", "extracting", "missing permissions", "welcome",
                                       "language", "sign in", "qr code", "account name", "password", "menu", "select")
                   if label in words]
        if markers != last:
            print("Screen:", ", ".join(markers) or "transition")
            last = markers
        if any(label in markers for label in failures):
            raise RuntimeError("Steam installation or startup failed")
        if ("language" in markers and "select" in markers) or ("sign in" in markers and
                any(label in markers for label in ("qr code", "account name", "password", "menu"))):
            console.command("! /bin/busybox pidof foot && ! /bin/busybox pidof alpengleam-setup && "
                            "/bin/busybox pidof steamwebhelper && "
                            "for pid in $(/bin/busybox pidof steam); do "
                            "grep -Eq '^Uid:[[:space:]]+770[[:space:]]' /proc/$pid/status && "
                            "/bin/busybox tr '\\000' '\\n' < /proc/$pid/cmdline | grep -Fxq -- -gamepadui "
                            "&& echo GAMEPAD; done | grep -qx GAMEPAD", "Valve gamepad UI as UID 770")
            print("PASS: Valve Steam and steamwebhelper reached the visible pre-login UI")
            return
        time.sleep(4)
    raise RuntimeError("No visible Steam gamepad interface before timeout")


def verify(console, work, desktop, screens, password):
    reply = desktop["qmp_reply"]
    console.expect(b"login:", "boot", 120, reject=b"Kernel panic")
    first = password is None
    if first:
        password = console.first_login()
    else:
        console.send("root")
        console.authenticate(password)
    console.command("grep -q ' /state bcachefs rw' /proc/mounts && grep -q ' /var/lib/alpenglow ' /proc/mounts",
                    "persistent state")
    if first:
        console.command("for i in $(/bin/busybox seq 1 60); do /bin/busybox pidof alpengleam-setup && "
                        "grep -q '^nameserver ' /etc/resolv.conf && break; sleep 1; done; "
                        "grep -q '^nameserver ' /etc/resolv.conf", "networked first boot")
        visible_setup(console, work, desktop, ("Install Steam", "Desktop", "next boot"), 720)
        Image.open(work / "screen.ppm").save(screens / "setup.png")
        print("PASS: first boot offered Steam installation on the new state disk")
        type_keys(work, "\n", reply)
    wait_for_steam(console, work, desktop, 1200 if first else 300)
    if first:
        return password
    print("PASS: second boot returned to Steam without input in the graphical session")
    qmp(work, [{"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": key}
        for key in ("ctrl", "1")], "hold-time": 100}}], reply)
    click(work, desktop, menu_item(work, desktop, "power"))
    switch = menu_item(work, desktop, "switch to desktop")
    # Keep only the menu, not any underlying login details or QR code.
    with Image.open(work / "screen.ppm") as frame:
        frame.crop((max(0, switch[0] - 90), switch[1] - 22, switch[0] + 330, switch[1] + 22)).save(
            screens / "switch.png")
    click(work, desktop, switch)
    console.command("for i in $(/bin/busybox seq 1 60); do /bin/busybox pidof foot && break; sleep 1; done; "
                    "test $(/bin/busybox pidof foot | wc -w) = 1 && ! /bin/busybox pidof steam && sleep 2",
                    "Switch to Desktop from Valve's menu")
    type_keys(work, "id -u > /tmp/switched\n", reply)
    console.command("sleep 1; grep -qx 770 /tmp/switched", "keyboard input in switched Desktop")
    desktop["screendump"](work)
    Image.open(work / "screen.ppm").save(screens / "desktop.png")
    print("PASS: Switch to Desktop stopped Steam and opened a working shell as UID 770")


def diagnostics(console):
    # Do not let a disconnected guest hide the original test failure.
    try:
        console.send("echo DIAG-BEGIN; /bin/busybox df -h /state /dev/shm /tmp; "
                     "for app in foot alpengleam-setup flatpak steam steamwebhelper Xwayland; do "
                     "/bin/busybox pidof $app >/dev/null && echo running:$app; done; "
                     "tail -n 12 /run/user/770/steam-setup.log; echo DIAG-END")
        console.expect(rb"\nDIAG-BEGIN\r?\n", "diagnostics", 5)
        output = console.expect(rb"\nDIAG-END\r?\n", "diagnostics", 10)
    except (OSError, RuntimeError):
        print("Guest diagnostics unavailable")
        return
    for line in output.decode(errors="replace").splitlines():
        if re.match(r"^(/dev/vda|tmpfs |running:|error:|Warning:|Steam setup:)", line):
            print(line[:300])


def main():
    scripts = Path(sys.argv[1]) / "scripts"
    acceptance = runpy.run_path(str(scripts / "test-release-image-acceptance.py"))
    desktop = runpy.run_path(str(scripts / "test-release-desktop-boot.py"))
    build = Path(__file__).resolve().parents[1] / "build"
    screens = build / "steam-screens"
    screens.mkdir(exist_ok=True)
    args = ["qemu-system-x86_64", "-accel", "kvm", "-cpu", "host", "-machine", "q35",
            "-m", "6144", "-smp", "4", "-nodefaults", "-no-reboot", "-display", "none", "-monitor", "none",
            "-device", "virtio-gpu-pci,xres=1280,yres=720", "-device", "virtio-keyboard-pci",
            "-device", "virtio-tablet-pci", "-nic", "user,model=e1000e,ipv6=off",
            "-serial", "unix:serial.sock,server=on,wait=off", "-qmp", "unix:qmp.sock,server=on,wait=off",
            "-drive", "file=../disk.qcow2,format=qcow2,if=virtio"]
    password = None
    with tempfile.TemporaryDirectory(dir="/tmp") as directory:
        shutil.copyfile(build / "alpengleam-x86_64.qcow2", Path(directory) / "disk.qcow2")
        for boot in (1, 2):
            print(f"Boot {boot}: starting KVM")
            work = Path(directory) / str(boot)
            work.mkdir()
            proc = subprocess.Popen(args, cwd=work)
            try:
                console = acceptance["Console"](proc, work / "serial.sock")
                try:
                    password = verify(console, work, desktop, screens, password)
                    if boot == 1:
                        console.send("/bin/busybox sync; /bin/busybox reboot -f")
                        if proc.wait(timeout=120) != 0:
                            raise RuntimeError("guest reboot failed")
                except (RuntimeError, OSError, subprocess.SubprocessError):
                    diagnostics(console)
                    raise
                finally:
                    console.close()
            finally:
                acceptance["stop"](proc)


if __name__ == "__main__":
    main()
