"""Disposable Dashboard release APK timing fixture. No distribution."""

import base64
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
import time
import zipfile
from pathlib import Path

abi, phase = sys.argv[1:3]
tools = Path(os.environ["ANDROID_HOME"]) / "build-tools/36.0.0"
work = Path("build/measure")
work.mkdir(exist_ok=True, parents=True)
base = work / "base.apk"
full = Path("build/app/outputs/flutter-apk/app-release.apk")
archs = {"arm64-v8a": "android-arm64"}
if abi == "universal":
    archs = {"armeabi-v7a": "android-arm", **archs, "x86_64": "android-x64"}


def log(s):
    print("MEASURE", s, flush=True)


def run(*args):
    subprocess.run(args, check=True)


def output(*args):
    return subprocess.check_output(args, text=True)


def timed(name, f):
    start = time.monotonic()
    f()
    log(f"{name}_ms={round(1000 * (time.monotonic() - start))}")


def digest(folder, manifest):
    h = hashlib.sha256()
    for kind in ("flutter_assets", "native_assets"):
        for p in sorted((folder / kind).rglob("*")):
            if p.is_file() and p.name != ".last_build_id":
                h.update(str(p.relative_to(folder)).encode())
                data = p.read_bytes()
                if p == folder / "flutter_assets/NativeAssetsManifest.json":
                    assert json.loads(data) == json.loads(manifest)
                    data = manifest
                h.update(hashlib.sha256(data).digest())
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
            log(
                f"{a} libapp_sha256={hashlib.sha256(z.read(f'lib/{a}/libapp.so')).hexdigest()}"
            )
    log(f"verified={number} apk_bytes={apk.stat().st_size}")


def gradle(number):
    flags = ["--target-platform", "android-arm64"] if abi == "arm64" else []
    run("flutter", "build", "apk", "--release", f"--build-number={number}", *flags)


def change_label():
    source = Path("lib/auth/auth_page.dart")
    old = source.read_text()
    assert old.count("context.t.auth.signInSubtitle,") == 1
    new = """'Lightning · Build ${const String.fromEnvironment('FLUTTER_BUILD_NUMBER')}',"""
    source.write_text(old.replace("context.t.auth.signInSubtitle,", new))


def assemble(number):
    flags = ["FLUTTER_BUILD_NAME=2.5.5", f"FLUTTER_BUILD_NUMBER={number}"]
    sdk = json.loads(output("flutter", "--version", "--machine"))
    assert sdk["frameworkVersion"] == "3.50.3"
    flags += [
        "FLUTTER_VERSION=3.50.3",
        "FLUTTER_CHANNEL=" + sdk["channel"],
        "FLUTTER_GIT_URL=" + sdk["repositoryUrl"],
        "FLUTTER_FRAMEWORK_REVISION=" + sdk["frameworkRevision"][:10],
        "FLUTTER_ENGINE_REVISION=" + sdk["engineRevision"][:10],
        "FLUTTER_DART_VERSION=" + sdk["dartSdkVersion"],
    ]
    encoded = ",".join(base64.b64encode(x.encode()).decode() for x in flags)
    run(
        "flutter",
        "assemble",
        "--no-version-check",
        f"--output={work}/out",
        "-dTargetFile=lib/main.dart",
        "-dTargetPlatform=android",
        "-dBuildMode=release",
        "-dTreeShakeIcons=true",
        "--DartDefines=" + encoded,
        "-dAndroidArchs=" + " ".join(archs.values()),
        "-dMinSdkVersion=24",
        *("android_aot_bundle_release_" + a for a in archs.values()),
    )


def dashboard_manifest(data):
    # This fixture only supports Dashboard's integer versionCode 1001.
    offset = 8
    while offset < len(data):
        kind, header, size = struct.unpack_from("<HHI", data, offset)
        assert 8 <= header <= size <= len(data) - offset
        if kind == 0x0180:
            ids = struct.unpack_from(f"<{(size - header) // 4}I", data, offset + header)
        if kind == 0x0102:
            start, stride, count = struct.unpack_from("<HHH", data, offset + header + 8)
            for index in range(count):
                at = offset + header + start + index * stride
                name, raw, tag, value = struct.unpack_from("<4I", data, at + 4)
                if name < len(ids) and ids[name] == 0x0101021B:
                    assert (raw, tag, value) == (0xFFFFFFFF, 0x10000008, 1001)
                    return data[: at + 16] + struct.pack("<I", 1002) + data[at + 20 :]
            break
        offset += size
    raise ValueError("Unexpected manifest")


def package(number):
    out = work / "out"
    with zipfile.ZipFile(base) as z:
        native = z.read("assets/flutter_assets/NativeAssetsManifest.json")
        assert digest(out, native) == z.comment.decode(), "Asset mismatch"
        manifest = z.read("AndroidManifest.xml")
    raw, aligned = work / "raw.apk", work / "aligned.apk"
    apk = work / f"{number}.apk"
    run("zip", "-q", "-U", base, "-x", "AndroidManifest.xml", "--out", raw)
    with zipfile.ZipFile(raw, "a") as z:
        if number == 1002:
            manifest = dashboard_manifest(manifest)
        z.writestr("AndroidManifest.xml", manifest, zipfile.ZIP_DEFLATED)
        binaries = sorted(
            (tools.parents[1] / "ndk").glob(
                "*/toolchains/llvm/prebuilt/*/bin/llvm-strip"
            )
        )
        strip = binaries[-1] if binaries else shutil.which("llvm-strip")
        log(f"ndk_strip={bool(strip)}")
        for a in archs:
            lib = out / a / "app.so"
            if strip:
                run(strip, "--strip-unneeded", lib)
            z.write(lib, f"lib/{a}/libapp.so", zipfile.ZIP_STORED)
    run(tools / "zipalign", "-f", "-P", "16", "4", raw, aligned)
    key = work / "scratch.keystore"
    if not key.exists():
        run(
            "keytool",
            "-genkeypair",
            "-keystore",
            key,
            "-alias",
            "local",
            "-storepass",
            "android",
            "-keypass",
            "android",
            "-keyalg",
            "RSA",
            "-validity",
            "2",
            "-dname",
            "CN=Disposable Android Benchmark",
        )
    run(
        tools / "apksigner",
        "sign",
        "--ks",
        key,
        "--ks-pass",
        "pass:android",
        "--v4-signing-enabled",
        "false",
        "--out",
        apk,
        aligned,
    )
    check(apk, number)


def smoke():
    import xml.etree.ElementTree as ET

    adb = ("adb", "-s", sys.argv[3])
    package_id = "org.openci.dashboard.prod"
    run(*adb, "shell", "cmd", "connectivity", "airplane-mode", "enable")
    run(*adb, "shell", "svc", "wifi", "disable")
    log("device=" + output(*adb, "shell", "getprop", "ro.product.cpu.abi").strip())
    for number in (1001, 1002):
        apk = work / f"{number}.apk"
        run(*adb, "install", "-r", apk)
        assert f"versionCode={number} " in output(
            *adb, "shell", "dumpsys", "package", package_id
        )
        run(
            *adb,
            "shell",
            "am",
            "start",
            "-W",
            "-n",
            package_id + "/com.example.dashboard.MainActivity",
        )
        label = (
            "Sign in to your account" if number == 1001 else "Lightning · Build 1002"
        )
        for attempt in range(15):
            time.sleep(2)
            try:
                run(*adb, "shell", "uiautomator", "dump", "/sdcard/check.xml")
                nodes = list(
                    ET.fromstring(
                        output(*adb, "exec-out", "cat", "/sdcard/check.xml")
                    ).iter("node")
                )
            except (subprocess.CalledProcessError, ET.ParseError):
                continue
            labels = {n.get("content-desc") or n.get("text") for n in nodes}
            if (
                {"OpenCI", label, "Sign in", "Continue with Google"} <= labels
                and sum(n.get("class") == "android.widget.EditText" for n in nodes) == 2
                and any(
                    n.get("content-desc") == "Continue with Google"
                    and n.get("enabled") == "true"
                    for n in nodes
                )
            ):
                log(f"ui={number} label_and_fields_verified=true")
                break
        else:
            raise RuntimeError("Unexpected sign-in screen")


log(
    f"{abi} {phase} cpu={os.cpu_count()} mem_kib={Path('/proc/meminfo').read_text().split()[1]}"
)
if phase in ("control", "hit"):
    change_label()
    if phase == "control":
        timed("gradle", lambda: gradle(1002))
        timed("verify", lambda: check(full, 1002))
    else:
        log(
            f"base_bytes={base.stat().st_size} sha256={hashlib.sha256(base.read_bytes()).hexdigest()}"
        )
        timed("aot", lambda: assemble(1002))
        timed("repack", lambda: package(1002))
elif phase == "old":
    run("git", "restore", "--", "lib/auth/auth_page.dart")
    assemble(1001)
    package(1001)
elif phase == "smoke":
    smoke()
