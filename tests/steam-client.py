"""Opt-in KVM test. Use the real Steam client, a new disposable disk and no Steam account."""

from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import time

from PIL import Image, ImageOps

from qemu import qmp, type_keys, visible_setup


def screen(work, desktop, region=None):
    desktop["screendump"](work)
    image, left, top = "screen.ppm", 0, 0
    if region:
        # The contrast of the page behind the menu changes sparse OCR results.
        image, left, top = "menu.ppm", region[0], region[1]
        with Image.open(work / "screen.ppm") as frame:
            if frame.size != (1280, 720):
                raise RuntimeError("Unexpected Steam menu resolution")
            frame.crop(region).save(work / image)
    data = subprocess.check_output(
        ["tesseract", image, "stdout", "-l", "eng", "--psm", "11", "tsv"],
        text=True, cwd=work, timeout=15, stderr=subprocess.DEVNULL,
    )
    words = []
    for line in data.splitlines()[1:]:
        row = line.split("\t")
        if len(row) == 12 and row[0] == "5":
            x, y, w, h = map(int, row[6:10])
            words.append((row[11].lower(), left + x + w // 2, top + y + h // 2))
    return words


def menu_item(work, desktop, label, region):
    # Click only a recognized Steam menu item. Never advance onboarding or sign in.
    if label == "power":
        landmarks = {"accessibility": 338, "about": 383}
        target_x, target_y = 82, 429
    elif label == "switch to desktop":
        landmarks = {"power": 221, "restart": 361}
        target_x, target_y = 620, 411
    else:
        raise ValueError("Not a Desktop switch action")
    parts = label.split()
    deadline = time.monotonic() + 30
    previous = None
    seen = set()
    while time.monotonic() < deadline:
        words = screen(work, desktop, region)
        seen.update(w for w, _, _ in words if w in landmarks or w in parts)
        found = None
        # The label alone can appear outside its menu. Require another row
        # from that same menu and a stable target in the expected position.
        if any(w in landmarks and abs(y - landmarks[w]) < 15 for w, _, y in words):
            # Tesseract sometimes reads the sidebar's power icon as a letter.
            row = [(w, x, y) for w, x, y in words if x >= 50 and abs(y - target_y) < 15]
            if [w for w, _, _ in row] == parts and abs(row[-1][1] - target_x) < 30:
                found = row[-1][1:]
        if found and found == previous:
            return found
        previous = found
        time.sleep(1)
    raise RuntimeError(f"Steam menu did not show {label!r}; recognized menu labels: {sorted(seen)}")


def desktop_confirmation(work, desktop, screens):
    # Sparse OCR misses white text on a blue button. Read each line from the
    # same frame, using the red channel for contrast. Never confirm by position.
    def line(box):
        red = frame.crop(box).getchannel("R")
        text = ImageOps.invert(red).resize((4 * red.width, 4 * red.height)).point(lambda v: 255 if v > 100 else 0)
        ImageOps.expand(text, 16, fill=255).save(work / "line.pgm")
        return subprocess.check_output([
            "tesseract", "line.pgm", "stdout", "-l", "eng", "--psm", "7",
        ], cwd=work, text=True, timeout=5, stderr=subprocess.DEVNULL).strip().lower()

    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        desktop["screendump"](work)
        with Image.open(work / "screen.ppm") as frame:
            if frame.size != (1280, 720):
                raise RuntimeError("Unexpected Steam confirmation resolution")
            if (line((350, 297, 580, 332)) == "switch to desktop" and
                    line((350, 335, 520, 364)).rstrip("?") == "are you sure" and
                    line((446, 385, 546, 414)) == "confirm" and line((730, 385, 840, 414)) == "cancel"):
                frame.crop((340, 274, 940, 445)).save(screens / "confirm.png")
                return 495, 399
        time.sleep(1)
    raise RuntimeError("Missing Switch to Desktop confirmation; no further input sent")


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
        # Require the menu hint on two successive sign-in frames before sending Ctrl+1.
        stable = markers == last
        if markers != last:
            print("Screen:", ", ".join(markers) or "transition")
            last = markers
        if any(label in markers for label in failures):
            raise RuntimeError("Steam installation or startup failed")
        if stable and "menu" in markers and "sign in" in markers and any(
                label in markers for label in ("qr code", "account name", "password")):
            console.command("! /bin/busybox pidof foot && ! /bin/busybox pidof alpengleam-setup && "
                            "/bin/busybox pidof gamescope && /bin/busybox pidof steamwebhelper && "
                            "for pid in $(/bin/busybox pidof steam); do "
                            "grep -Eq '^Uid:[[:space:]]+770[[:space:]]' /proc/$pid/status && "
                            "/bin/busybox tr '\\000' '\\n' < /proc/$pid/cmdline | grep -Fxq -- -gamepadui "
                            "&& echo GAMEPAD; done | grep -qx GAMEPAD", "Valve gamepad UI as UID 770")
            print("PASS: Valve Steam and steamwebhelper reached the visible pre-login UI")
            return
        time.sleep(4)
    raise RuntimeError("No visible Steam gamepad interface before timeout")


def verify(console, work, desktop, screens, password, height):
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
        visible_setup(console, work, desktop, ("Install Steam", "Desktop", "next boot"), height)
        Image.open(work / "screen.ppm").save(screens / "setup.png")
        print("PASS: first boot offered Steam installation on the new state disk")
        type_keys(work, "\n", reply)
    wait_for_steam(console, work, desktop, 1200 if first else 300)
    # The outer window can fill the display while Steam still renders at 720p.
    # Query Gamescope's nested output, not the Wayland display that hosts it.
    console.command("/bin/busybox su -s /bin/sh alpenglow -c 'XDG_RUNTIME_DIR=/run/user/770 "
                    "WAYLAND_DISPLAY=gamescope-0 SDL_VIDEO_DRIVER=wayland /usr/bin/alpengleam-setup display' "
                    f"| grep -Fxq 1280x{height}", f"Gamescope nested mode 1280×{height}")
    with Image.open(work / "screen.ppm") as frame:
        if frame.size != (1280, height) or frame.getbbox() != (0, 0, 1280, height):
            raise RuntimeError(f"Steam rendered {frame.getbbox()} on a {frame.size} display")
    print(f"PASS: Gamescope reported 1280×{height} and Game Mode filled the display")
    if first:
        return password
    print("PASS: second boot returned to Steam without input in the graphical session")
    qmp(work, [{"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": key}
        for key in ("ctrl", "1")], "hold-time": 100}}], reply)
    power = menu_item(work, desktop, "power", (0, 0, 228, 720))
    click(work, desktop, power)
    panel = (480, 190, 800, 490)
    switch = menu_item(work, desktop, "switch to desktop", panel)
    # Keep only the menu, not any underlying login details or QR code.
    with Image.open(work / "screen.ppm") as frame:
        frame.crop(panel).save(screens / "switch.png")
    click(work, desktop, switch)
    click(work, desktop, desktop_confirmation(work, desktop, screens))
    console.command("for i in $(/bin/busybox seq 1 60); do /bin/busybox pidof foot && break; sleep 1; done; "
                    "test $(/bin/busybox pidof foot | wc -w) = 1 && ! /bin/busybox pidof steam && "
                    "! /bin/busybox pidof steamwebhelper && ! /bin/busybox pidof gamescope && sleep 2",
                    "Switch to Desktop from Valve's menu")
    type_keys(work, "id -u > /tmp/switched\nid -u\n", reply)
    console.command("sleep 1; grep -qx 770 /tmp/switched", "keyboard input in switched Desktop")
    if not any(word == "770" and x < 100 for word, x, _ in screen(work, desktop)):
        raise RuntimeError("No visible id -u output in the switched terminal")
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
            "-device", "virtio-keyboard-pci", "-device", "virtio-tablet-pci", "-nic", "user,model=e1000e,ipv6=off",
            "-serial", "unix:serial.sock,server=on,wait=off", "-qmp", "unix:qmp.sock,server=on,wait=off",
            "-drive", "file=../disk.qcow2,format=qcow2,if=virtio"]
    password = None
    with tempfile.TemporaryDirectory(dir="/tmp") as directory:
        shutil.copyfile(build / "alpengleam-x86_64.qcow2", Path(directory) / "disk.qcow2")
        for boot, height in enumerate((800, 720), 1):
            print(f"Boot {boot}: starting KVM at 1280×{height}")
            work = Path(directory) / str(boot)
            work.mkdir()
            proc = subprocess.Popen(args + ["-device", f"virtio-gpu-pci,xres=1280,yres={height}"], cwd=work)
            try:
                console = acceptance["Console"](proc, work / "serial.sock")
                try:
                    password = verify(console, work, desktop, screens, password, height)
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
