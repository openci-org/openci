"""Exercise the Flutter UI and Android pairing dialogs on two disposable AVDs."""
import json
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

A, B = "emulator-5554", "emulator-5556"
PACKAGE = "org.openci.ble_pairing_sample"
ACTIVITY = PACKAGE + "/.MainActivity"
MAC = r"[0-9A-F]{2}(?::[0-9A-F]{2}){5}"


def adb(device, *args, timeout=20):
    return subprocess.check_output(
        ["adb", "-s", device, *args], text=True, errors="replace", timeout=timeout
    ).strip()


def logs(device):
    return adb(device, "logcat", "-d", "-v", "raw", "-s", "BlePairSample:I", "*:S")


def hierarchy(device):
    try:
        output = adb(device, "exec-out", "timeout", "8", "uiautomator", "dump", "/dev/tty", timeout=14)
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
        return []
    start, end = output.find("<hierarchy"), output.rfind("</hierarchy>")
    if start < 0 or end < start:
        return []
    return list(ET.fromstring(output[start:end + len("</hierarchy>")]).iter("node"))


def labels(node):
    return [node.get("text", "").strip(), node.get("content-desc", "").strip()]


def tap_node(device, node):
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", node.get("bounds")))
    adb(device, "shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))


def tap_flutter(device, label):
    deadline = time.monotonic() + 40
    while time.monotonic() < deadline:
        for node in hierarchy(device):
            if node.get("package") == PACKAGE and label in labels(node):
                tap_node(device, node)
                return
        time.sleep(0.4)
    raise RuntimeError(f"{device}: missing Flutter button {label!r}")


def require_log(device, pattern, timeout=30):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        match = re.search(pattern, logs(device), re.MULTILINE)
        if match:
            return match
        time.sleep(0.5)
    raise RuntimeError(f"{device}: missing event {pattern}")


def launch(device):
    adb(device, "shell", "am", "start", "-W", "-n", ACTIVITY)


def accept_android_pairing(device):
    nodes = [n for n in hierarchy(device) if n.get("package") in (
        "com.android.settings", "com.android.systemui", "com.android.bluetooth",
        "com.google.android.bluetooth", "android")]
    words = {s.lower() for n in nodes for s in labels(n) if s}
    if not any("pair" in s for s in words):
        return False
    for node in nodes:
        if any(s.lower() in {"pair", "pair & connect", "pair and connect", "ok"}
               for s in labels(node)):
            tap_node(device, node)
            print(f"{device}: confirmed Android pairing dialog", flush=True)
            return True
    for node in nodes:
        if any("pairing request" in s.lower() or "tap to pair" in s.lower() for s in labels(node)):
            tap_node(device, node)
            print(f"{device}: opened Android pairing notification", flush=True)
            return True
    return False


def prepare_device(device, apk):
    adb(device, "shell", "input", "keyevent", "KEYCODE_WAKEUP")
    adb(device, "shell", "wm", "dismiss-keyguard")
    adb(device, "shell", "settings", "put", "system", "screen_off_timeout", "600000")
    adb(device, "shell", "cmd", "bluetooth_manager", "enable")
    adb(device, "install", "-g", apk, timeout=120)
    adb(device, "logcat", "-c")


def verify(apk):
    for device in (A, B):
        prepare_device(device, apk)
        launch(device)
        require_log(device, r"Saved bonds \(0\):")
    print("Both fresh devices reported zero saved bonds", flush=True)

    tap_flutter(B, "Advertise")
    require_log(B, "Advertising pairing service")
    started = time.monotonic()
    tap_flutter(A, "Find and pair")
    central_peer = require_log(A, f"Found peripheral: ({MAC})", 50)[1]
    peripheral_peer = require_log(B, f"Peripheral connected: ({MAC})", 30)[1]
    print("Flutter sample discovered the advertisement and connected over LE", flush=True)

    deadline = time.monotonic() + 100
    next_shade = time.monotonic() + 8
    while time.monotonic() < deadline:
        missing = [d for d in (A, B) if "BONDING -> BONDED" not in logs(d)]
        if not missing:
            break
        for device in missing:
            if not accept_android_pairing(device) and time.monotonic() > next_shade:
                adb(device, "shell", "cmd", "statusbar", "expand-notifications")
                if not accept_android_pairing(device):
                    adb(device, "shell", "cmd", "statusbar", "collapse")
        if time.monotonic() > next_shade:
            next_shade = time.monotonic() + 7
    for device, peer in ((A, central_peer), (B, peripheral_peer)):
        require_log(device, f"Bond {peer}: NONE -> BONDING", 3)
        require_log(device, f"Bond {peer}: BONDING -> BONDED", 3)
    seconds = round(time.monotonic() - started, 2)
    served = require_log(B, r"Encrypted value served: ([a-f0-9]{32})")[1]
    received = require_log(A, r"Encrypted value read: ([a-f0-9]{32})")[1]
    if served != received:
        raise RuntimeError("Encrypted characteristic mismatch")

    stored = {}
    for device in (A, B):
        stored[device] = require_log(device, rf"Saved bonds \(1\): ({MAC}) BONDED")[1]
        print(device, logs(device), sep="\n", flush=True)
        adb(device, "shell", "am", "force-stop", PACKAGE)
        adb(device, "logcat", "-c")
    for device in (A, B):
        adb(device, "shell", "cmd", "statusbar", "collapse")
        launch(device)
        require_log(device, rf"Saved bonds \(1\): {stored[device]} BONDED", 45)
        print(f"{device} after app restart:", logs(device), sep="\n", flush=True)
    print("PAIRING_RESULT " + json.dumps({
        "central_peer": central_peer, "peripheral_peer": peripheral_peer,
        "central_bond": "BONDED", "peripheral_bond": "BONDED",
        "central_saved_peer": stored[A], "peripheral_saved_peer": stored[B],
        "encrypted_read_hex": received, "persisted_after_app_restart": True,
        "seconds_from_find_to_observed_bonds": seconds,
    }, sort_keys=True), flush=True)


if __name__ == "__main__":
    try:
        verify(sys.argv[1])
    except Exception:
        for d in (A, B):
            try:
                print(d, logs(d), sep="\n", flush=True)
                nodes = hierarchy(d)
                print("Visible UI:", [(n.get("package"), labels(n)) for n in nodes
                                      if any(labels(n))][-35:], flush=True)
            except Exception as error:
                print("Could not collect diagnostics:", error, flush=True)
        raise
