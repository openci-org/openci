"""Materialize a CLI working tree and collect Flutter golden PNGs inside the guest."""
import base64
import gzip
import hashlib
import json
import shutil
import tempfile
from pathlib import Path
import subprocess
import sys

MIB = 1024 * 1024
MAX_SOURCE = 128 * MIB
MAX_RESULT = 64 * MIB


def checked_path(root, name):
    if not isinstance(name, str) or any(
        part in ("", ".", "..") or part.lower() == ".git" for part in name.split("/")
    ) or any(ord(c) < 32 or 127 <= ord(c) <= 159 or c in "\\:" for c in name):
        raise ValueError("Invalid snapshot path")
    path = root
    for part in name.split("/"):
        path /= part
        if path.is_symlink():
            raise ValueError("Symbolic links are unsupported: " + name)
    return path


def restore(root, archive, digest, base):
    if archive.stat().st_size > MAX_SOURCE + MIB:
        raise ValueError("Source archive too large")
    with archive.open("rb") as f:
        checksum = hashlib.sha256()
        for chunk in iter(lambda: f.read(MIB), b""):
            checksum.update(chunk)
    if checksum.hexdigest() != digest:
        raise ValueError("Source checksum mismatch")
    with gzip.open(archive) as f:
        raw = f.read(2 * MAX_SOURCE + 1)
    if len(raw) > 2 * MAX_SOURCE:
        raise ValueError("Expanded snapshot too large")
    snapshot = json.loads(raw)
    if snapshot["version"] != 1 or snapshot["base"] != (base or None):
        raise ValueError("Snapshot base mismatch")
    if base:
        actual = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip()
        if actual != base:
            raise ValueError("Wrong checkout for snapshot")
    elif any(root.iterdir()):
        raise ValueError("Full snapshot must use an empty checkout")
    if len(snapshot["files"]) > 20000:
        raise ValueError("Too many source files")
    # Only materialize files the caller possesses. Discard the base checkout,
    # including Git objects, before any project code can run.
    with tempfile.TemporaryDirectory(dir=root.parent) as tmp:
        fresh = Path(tmp) / "working"
        fresh.mkdir()
        seen = set()
        size = 0
        for item in snapshot["files"]:
            name = item["path"]
            target = checked_path(fresh, name)
            if name in seen:
                raise ValueError("Duplicate snapshot path")
            seen.add(name)
            if "data" in item:
                data = base64.b64decode(item["data"], validate=True)
                size += len(data)
            else:
                source = checked_path(root, name)
                if not base or not source.is_file() or source.stat().st_size > 64 * MIB:
                    raise ValueError("Invalid base file")
                data = source.read_bytes()
            if size > MAX_SOURCE or len(data) > 64 * MIB:
                raise ValueError("Source files too large")
            if hashlib.sha256(data).hexdigest() != item["sha256"]:
                raise ValueError("Source file checksum mismatch: " + name)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            target.chmod(0o755 if item["executable"] else 0o644)
        root.rename(Path(tmp) / "original")
        fresh.rename(root)


def baselines(package):
    files = {}
    for path in (package / "test").rglob("*.png"):
        rel = path.relative_to(package)
        if "goldens" not in rel.parts[1:-1]:
            continue
        checked_path(package, rel.as_posix())
        if not path.is_file() or path.stat().st_size > MAX_RESULT:
            raise ValueError("Invalid golden file")
        files[rel.as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
    return files


def render(root, package_name, output):
    package = root if package_name == "." else checked_path(root, package_name)
    if not (package / "pubspec.yaml").is_file():
        raise ValueError("Flutter package not found")
    before = baselines(package)
    subprocess.run(["flutter", "pub", "get"], cwd=package, check=True)
    hook = checked_path(package, "tool/openci_goldens.dart")
    command = ["dart", "run", str(hook)] if hook.is_file() else ["flutter", "test", "--no-pub"]
    subprocess.run([*command, "--update-goldens"], cwd=package, check=True)
    after = baselines(package)
    if not after:
        raise ValueError("No golden PNGs found under test/**/goldens/")
    files = []
    size = 0
    for name, digest in sorted(after.items()):
        if before.get(name) == digest:
            continue
        data = checked_path(package, name).read_bytes()
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            raise ValueError("Golden is not a PNG: " + name)
        size += 4 * ((len(data) + 2) // 3) + len(name.encode()) * 6 + 150
        if size > MAX_RESULT or len(files) >= 2048:
            raise ValueError("Golden result too large")
        files.append({"path": name, "sha256": digest, "data": base64.b64encode(data).decode()})
    with output.open("x") as f:
        json.dump({"version": 1, "files": files}, f, separators=(",", ":"))


if __name__ == "__main__":
    root = Path(sys.argv[2]).resolve(strict=True)
    if sys.argv[1] == "restore":
        restore(root, Path(sys.argv[3]), sys.argv[4], sys.argv[5])
    elif sys.argv[1] == "render":
        render(root, sys.argv[3], Path(sys.argv[4]))
    else:
        sys.exit("Unknown golden operation")
