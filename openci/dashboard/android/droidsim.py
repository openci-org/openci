"""Run the Dashboard login experiment in an isolated OpenCI job."""

import base64
import hashlib
import os
from pathlib import Path
import platform
import re
import shutil
import statistics
import subprocess
import tempfile
from time import monotonic
import zipfile


APP = "org.openci.dashboard.prod"
TARGET = "integration_test/dashboard_login_test.dart"
MAC = (platform.system(), platform.machine()) == ("Darwin", "arm64")
TARGET_PLATFORM = "android-arm64" if MAC else "android-x64"
CLI_BASE = "https://dl.google.com/android/cli/1.1.17205650"
CLI = CLI_BASE + ("/darwin_arm64/android-cli" if MAC else "/linux_x86_64/android-cli")
CLI_SHA256 = (
    "7e0dd284b4f0e61d715d87e33905f77ab9a04a2b2567cf12f0f56a99e48aa9f6" if MAC
    else "b212fd14721f4d8eb384da72901230546bc67277a211eb1f41ef32f964896981"
)
WHEEL_SHA256 = (
    "b1ae3173414b5fc5f538a726c4e48ea97edc0d2cdc11f103afee655c463fa742" if MAC
    else "c7e46fcec401dd990405049d2e2f475e2b397779df2519b544b8aab515195282"
)
WHEEL = (
    "https://files.pythonhosted.org/packages/40/5c/f3d8a657d362cc93b81aab8feda487317da5b5d31c0e1fdfd5e986e55d17/"
    "imageio_ffmpeg-0.6.0-py3-none-macosx_11_0_arm64.whl" if MAC else
    "https://files.pythonhosted.org/packages/a0/2d/43c8522a2038e9d0e7dbdf3a61195ecc31ca576fb1527a528c877e87d973/"
    "imageio_ffmpeg-0.6.0-py3-none-manylinux2014_x86_64.whl"
)


def download(url, dest, digest):
    subprocess.run(["curl", "-fsSL", "--retry", "3", url, "-o", dest], check=True)
    if hashlib.sha256(dest.read_bytes()).hexdigest() != digest:
        raise RuntimeError(f"Checksum mismatch for {dest.name}")


def build():
    # Flutter strips dev plugins from release builds. Promote integration_test
    # only in the temporary CI checkout and restore the manifests afterwards.
    manifests = [Path("pubspec.yaml"), Path("../../pubspec.lock")]
    originals = [p.read_bytes() for p in manifests]
    try:
        subprocess.run(["flutter", "pub", "get"], check=True)
        subprocess.run(["flutter", "pub", "add", "--offline",
                        'integration_test:{"sdk":"flutter"}'], check=True)
        subprocess.run(["flutter", "build", "apk", "--config-only", "--release",
                        "--target-platform", TARGET_PLATFORM, "-t", TARGET],
                       check=True)
        env = os.environ.copy()
        names = ["DASHBOARD_PATROL_EMAIL", "DASHBOARD_PATROL_PASSWORD"]
        env["ORG_GRADLE_PROJECT_dart-defines"] = ",".join(
            base64.b64encode(f"{key}={env.pop(key)}".encode()).decode()
            for key in names
        )
        subprocess.run([
            # bash preserves the hyphen in ORG_GRADLE_PROJECT_dart-defines.
            "bash", "./gradlew", "--no-daemon", "--max-workers=2", "--console=plain",
            "-Dorg.gradle.jvmargs=-Xmx3500m -XX:MaxMetaspaceSize=1100m",
            "-PdroidSim=true", f"-Ptarget-platform={TARGET_PLATFORM}", "-Pshrink=false",
            f"-Ptarget={Path(TARGET).resolve()}",
            ":app:assembleRelease", ":app:assembleReleaseAndroidTest", "-x", "lintVitalRelease",
        ], cwd="android", env=env, check=True)
    finally:
        for path, contents in zip(manifests, originals):
            path.write_bytes(contents)


def encode(tmp, frames):
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        wheel = tmp / "ffmpeg.whl"
        download(WHEEL, wheel, WHEEL_SHA256)
        with zipfile.ZipFile(wheel) as archive:
            binary = next(f for f in archive.namelist() if "/binaries/ffmpeg-" in f)
            ffmpeg = tmp / "ffmpeg"
            ffmpeg.write_bytes(archive.read(binary))
            ffmpeg.chmod(0o700)
    files = sorted(p for p in frames.glob("*.png") if p.stem.isdigit())
    if files and not files[-1].read_bytes().endswith(b"IEND\xaeB`\x82"):
        files.pop()
    if len(files) < 2:
        raise RuntimeError("No complete recording")
    timestamps = [int(p.stem) for p in files]
    intervals = [(b - a) / 1e9 for a, b in zip(timestamps, timestamps[1:])]
    intervals.append(statistics.median(intervals))
    manifest = frames / "frames.ffconcat"
    with manifest.open("w") as f:
        for frame, delay in zip(files, intervals):
            f.write(f"file {frame.name}\noption framerate 1000\nduration {delay:.6f}\n")
        f.write(f"file {files[-1].name}\noption framerate 1000\n")
    video = Path("build/droidsim-video/login.mp4")
    video.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-y", "-f", "concat",
                    "-safe", "0", "-i", manifest, "-an", "-vf", "fps=20,format=yuv420p",
                    "-c:v", "libx264", "-threads", "2", "-movflags", "+faststart", video],
                   check=True)
    subprocess.run([ffmpeg, "-v", "error", "-xerror", "-i", video, "-f", "null", "-"],
                   check=True)
    print(f"Video: {len(files)} captures, {sum(intervals):.1f}s, {video.stat().st_size} bytes")


def run(tmp):
    if not MAC and (platform.system(), platform.machine()) != ("Linux", "x86_64"):
        raise RuntimeError("Expected Linux amd64 or macOS arm64")
    print(platform.platform())
    if not MAC:
        subprocess.run(["bash", Path(__file__).with_name("droidsim_linux.sh")], check=True)
    cli = tmp / "android-cli"
    download(CLI, cli, CLI_SHA256)
    cli.chmod(0o700)
    # Give the simulator a fresh home without CI credentials or earlier sessions.
    env = {"HOME": str(tmp), "PATH": os.environ["PATH"], "LANG": "C.UTF-8",
           "ANDROID_CLI_APKSIM": "1", "CI": "true", "ANDROID_CLI_DISABLE_ANALYTICS": "1"}
    if MAC:
        env.update(TMPDIR=str(tmp) + "/", ANDROID_USER_HOME=str(tmp / ".android"),
                   ANDROID_CLI_HOME=str(tmp / ".android/cli"))
    sim = [cli, "--no-metrics", "apksim", "--"]
    subprocess.run([*sim, "version"], check=True, env=env)
    build()
    base = Path("build/app/outputs/apk")
    # Retry only native startup crashes, never a failed login or assertion.
    if not MAC:
        env.update(XDG_RUNTIME_DIR=str(tmp), EGL_PLATFORM="surfaceless",
                   LIBGL_ALWAYS_SOFTWARE="1", LP_NUM_THREADS="2")
    for mode in (("default",) if MAC else ("mesa", "software")):
        print(f"Testing renderer: {mode}")
        if instrument(tmp, base, sim, env, mode):
            return
    # Distinguish a VM crash from one specific to AndroidJUnitRunner.
    print("Checking APK startup without instrumentation")
    direct = subprocess.run([
        *sim, (base / "release/app-release.apk").resolve(), "--headless", "--instance", "direct",
        "--renderer", "software", "--audio", "null", "--timeout", "10",
    ], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, timeout=40,
        text=True, errors="replace")
    print(f"Direct launch: exit {direct.returncode}")
    crash_diagnostics(direct.stdout)
    raise RuntimeError("DroidSim crashed before the test started")


def crash_diagnostics(output):
    for line in output.splitlines():
        if re.search(r"backtrace:|#0[0-9] |droidsim-ndk|EGL_|Vulkan|libGL| F | E flutter|E AndroidRuntime|cannot open|signal [0-9]", line):
            print(line[:230])
    # Print log tags without application data, even when no backtrace is available.
    tags = re.findall(r"\d+\s+\d+\s+[EWFI]\s+([a-zA-Z._0-9-]+)\s*:", output)
    print("Last log tags:", " ".join(tags[-18:]))


def run_instrumentation(command, env):
    # Sample the launcher and its descendants, excluding Gradle and encoding.
    peak_kib = 0
    deadline = monotonic() + 260
    with subprocess.Popen(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, errors="replace") as process:
        while True:
            try:
                output, _ = process.communicate(timeout=0.1)
                break
            except subprocess.TimeoutExpired:
                if monotonic() > deadline:
                    process.kill()
                    raise
                rows = subprocess.check_output(["ps", "-A", "-o", "pid=,ppid=,rss="], text=True)
                children = {}
                for row in rows.splitlines():
                    pid, parent, rss = map(int, row.split())
                    if parent != os.getpid() or pid == process.pid:
                        children.setdefault(parent, []).append((pid, rss))
                stack = [os.getpid()]
                total = 0
                while stack:
                    for pid, rss in children.pop(stack.pop(), []):
                        total += rss
                        stack.append(pid)
                peak_kib = max(peak_kib, total)
    print(f"Sampled child process RSS peak: {peak_kib / 1024:.1f} MiB")
    return subprocess.CompletedProcess(command, process.returncode, output)


def instrument(tmp, base, sim, env, mode):
    for apk in ["release/app-release.apk", "androidTest/release/app-release-androidTest.apk"]:
        subprocess.run([*sim, "install", "--instance", mode, (base / apk).resolve()],
                       check=True, env=env)
    flags = (["--renderer", "software", "-e", "software", "true"]
             if mode == "software" else [])
    started = monotonic()
    result = run_instrumentation([
        *sim, "am", "--instance", mode, "instrument", "-w", "-r", "--timeout", "220",
        "--audio", "null", *flags,
        "-e", "class", "com.example.dashboard.DashboardTest",
        APP + ".test/androidx.test.runner.AndroidJUnitRunner",
    ], env)
    print(f"Instrumentation: exit {result.returncode}, elapsed {monotonic() - started:.2f}s")
    # Forward only test status and runtime diagnostics. Keep app data out of logs.
    for line in result.stdout.splitlines():
        if re.match(r"^(INSTRUMENTATION_|OK \(|Tests run:|Time:|droidsim:)", line):
            print(line[:300])
        elif re.search(r"DroidSimProbe|FlutterLoader|UnsatisfiedLinkError|FATAL EXCEPTION|error while loading shared libraries|^.*[.]so[.:].*not found|^.*[.]so: cannot open|SIG(SEGV|ABRT)|DartVM|^Error:", line):
            print(line[:220])
    if "Fatal signal" in result.stdout:
        crash_diagnostics(result.stdout)
        if ("INSTRUMENTATION_STATUS: test=" not in result.stdout
                and "Activity launched" not in result.stdout):
            return False
    if (result.returncode or "OK (1 test)" not in result.stdout
            or "INSTRUMENTATION_STATUS_CODE: 0" not in result.stdout
            or "INSTRUMENTATION_STATUS: test=Dashboard signs in with email and password" not in result.stdout):
        raise RuntimeError("Dashboard login was not confirmed")
    root = tmp / ".apksim/run" / mode / "data/data" / APP / "files"
    encode(tmp, next(root.glob("capture-*")))
    return True


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="droidsim-", dir="/tmp") as work:
        run(Path(work))
