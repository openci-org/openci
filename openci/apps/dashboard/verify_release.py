"""Temporary PR check for release APKs. No distribution."""

import hashlib
import os
from pathlib import Path
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
import zipfile

mode, number, step = sys.argv[1:4]
tools = Path(os.environ["ANDROID_HOME"]) / "build-tools/36.0.0"
apk = Path("build/app/outputs/flutter-apk/app-release.apk")
sdk = Path.home() / "fvm/versions/3.50.3"
fixture = sdk / "engine/src/flutter/testing/android/native_activity/debug.keystore"
package = "org.openci.dashboard.prod"


def output(*args):
    return subprocess.check_output(args, text=True)


def prepare():
    # Both isolated VMs use Flutter's public Android test identity.
    assert fixture.is_file()
    properties = Path("android/key.properties")
    assert not properties.exists()
    properties.write_text(
        f"storeFile={fixture}\nkeyAlias=androiddebugkey\n"
        "storePassword=android\nkeyPassword=android\n"
    )
    if number == "1002":
        source = Path("lib/auth/auth_page.dart")
        text = source.read_text()
        original = "context.t.auth.signInSubtitle,"
        assert text.count(original) == 1
        label = """'Lightning · Build ${const String.fromEnvironment('FLUTTER_BUILD_NUMBER')}',"""
        source.write_text(text.replace(original, label))
    assert not apk.exists()
    print("CHECK", mode, number, "cpus", os.cpu_count(), "kib", Path("/proc/meminfo").read_text().split()[1])


def verify():
    certs = output(tools / "apksigner", "verify", "--print-certs", apk)
    cert = "4dfd5d24a2be948e39c23dd184b3e6a1bd93f2d631a1c96a1ff2d705327c060f"
    assert f"Signer #1 certificate SHA-256 digest: {cert}" in certs
    subprocess.run([tools / "zipalign", "-c", "-P", "16", "4", apk], check=True)
    info = output(tools / "aapt2", "dump", "badging", apk)
    assert f"name='{package}'" in info and "application-debuggable" not in info
    assert f"versionCode='{number}'" in info
    abis = {"arm64-v8a"} if mode == "arm64" else {"arm64-v8a", "armeabi-v7a", "x86_64"}
    with zipfile.ZipFile(apk) as z:
        assert "assets/flutter_assets/kernel_blob.bin" not in z.namelist()
        for lib in ("libapp.so", "libflutter.so"):
            assert {p for p in z.namelist() if p.endswith("/" + lib)} == {
                f"lib/{abi}/{lib}" for abi in abis
            }
        for abi in sorted(abis):
            digest = hashlib.sha256(z.read(f"lib/{abi}/libapp.so")).hexdigest()
            print("CHECK", abi, "libapp", digest)
    gradle = Path("android/.gradle").is_dir()
    print("CHECK", mode, number, "verified", apk.stat().st_size, "gradle", gradle)
    if number == "1002":
        assert not gradle, "Expected a fresh checkout without Gradle execution"


def smoke():
    adb = ("adb", "-s", sys.argv[4])
    output(*adb, "shell", "cmd", "connectivity", "airplane-mode", "enable")
    output(*adb, "shell", "svc", "wifi", "disable")
    assert "Success" in output(*adb, "install", "-r", apk)
    assert f"versionCode={number} " in output(*adb, "shell", "dumpsys", "package", package)
    output(*adb, "shell", "am", "start", "-W", "-n", package + "/com.example.dashboard.MainActivity")
    for _ in range(20):
        time.sleep(2)
        try:
            output(*adb, "shell", "uiautomator", "dump", "/sdcard/check.xml")
            ui = ET.fromstring(output(*adb, "exec-out", "cat", "/sdcard/check.xml"))
        except (subprocess.CalledProcessError, ET.ParseError):
            continue
        labels = {n.get("content-desc") or n.get("text") for n in ui.iter("node")}
        if {"OpenCI", "Lightning · Build 1002", "Sign in", "Continue with Google"} <= labels:
            assert sum(n.get("class") == "android.widget.EditText" for n in ui.iter("node")) == 2
            print("CHECK verified changed sign-in screen on emulator", number)
            return
    raise RuntimeError("Unexpected sign-in screen")


{"prepare": prepare, "verify": verify, "smoke": smoke}[step]()
