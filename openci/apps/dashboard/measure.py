"""Disposable Dashboard release APK timing fixture. No distribution."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import time
import zipfile

abi, phase = sys.argv[1:3]
tools = Path(os.environ["ANDROID_HOME"]) / "build-tools/36.0.0"
work = Path("build/measure")
work.mkdir(exist_ok=True, parents=True)
base = work / "base.apk"
full = Path("build/app/outputs/flutter-apk/app-release.apk")
archs = {"arm64-v8a": "android-arm64"}
if abi == "universal":
    archs.update({"armeabi-v7a": "android-arm", "x86_64": "android-x64"})


def log(s):
    print("MEASURE", s, flush=True)


def run(*args):
    subprocess.run(args, check=True)


def output(*args):
    return subprocess.check_output(args, text=True)


def timed(name, f):
    start = time.monotonic()
    f()
    log(f"{name}_ms={round(1000*(time.monotonic()-start))}")


def digest(folder):
    h = hashlib.sha256()
    for kind in ("flutter_assets", "native_assets"):
        for p in sorted((folder / kind).rglob("*")):
            if p.is_file() and p.name != ".last_build_id":
                h.update(str(p.relative_to(folder)).encode())
                h.update(hashlib.sha256(p.read_bytes()).digest())
    assert (folder / "flutter_assets/AssetManifest.bin").is_file()
    return h.hexdigest()


def check(apk, number):
    run(tools / "apksigner", "verify", apk)
    run(tools / "zipalign", "-c", "-P", "16", "4", apk)
    info = output(tools / "aapt2", "dump", "badging", apk)
    assert "name='org.openci.dashboard.prod'" in info
    assert f"versionCode='{number}'" in info and "application-debuggable" not in info
    with zipfile.ZipFile(apk) as z:
        assert {p for p in z.namelist() if p.endswith("/libapp.so")} == {
            f"lib/{a}/libapp.so" for a in archs
        }
        assert "assets/flutter_assets/kernel_blob.bin" not in z.namelist()
        for a in archs:
            log(f"{a} libapp_sha256={hashlib.sha256(z.read(f'lib/{a}/libapp.so')).hexdigest()}")
    log(f"verified={number} apk_bytes={apk.stat().st_size}")


def prepare():
    check(full, 1001)
    run("zip", "-q", "-U", full, "-x", "lib/*/libapp.so", "--out", base)
    with zipfile.ZipFile(base, "a") as z:
        assert not any(p.endswith("/libapp.so") for p in z.namelist())
        z.comment = digest(Path("build/app/intermediates/flutter/release")).encode()
    log(f"base_bytes={base.stat().st_size} sha256={hashlib.sha256(base.read_bytes()).hexdigest()}")


def gradle(number):
    flags = ["--target-platform", "android-arm64"] if abi == "arm64" else []
    run("flutter", "build", "apk", "--release", f"--build-number={number}", *flags)


log(f"{abi} {phase} cpu={output('nproc').strip()} mem_kib={Path('/proc/meminfo').read_text().split()[1]}")
if phase == "seed":
    timed("gradle", lambda: gradle(1001))
    timed("prepare", prepare)
