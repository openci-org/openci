"""One disposable build. The launcher supplies credentials on an anonymous fd."""
import base64
import codecs
import hashlib
import http.client
import json
import os
import re
import selectors
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
import uuid


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def request(url, token, data=None, method="POST", timeout=15):
    headers = {"Authorization": "Bearer " + token, "Content-Type": "application/json"}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.build_opener(NoRedirect).open(req, timeout=timeout) as response:
        body = response.read(8 * 1024 * 1024 + 1)
        if len(body) > 8 * 1024 * 1024:
            raise ValueError("Oversized response")
        return json.loads(body) if body else None


class Client:
    def __init__(self, config):
        self.config = config
        self.stop = threading.Event()
        self.deadline = config["deadline"]

    def check(self):
        if self.stop.is_set() or time.time() >= self.deadline:
            raise RuntimeError("Attempt stopped")

    def send(self, event, *, until=None, **fields):
        config = self.config
        message = dict(fields, event=event, jobId=config["jobId"], dispatchId=config["dispatchId"])
        body = json.dumps(message).encode()
        token = config["logToken" if event == "logs" else "controlToken"]
        deadline = min(until, self.deadline) if until is not None else self.deadline
        for attempt in range(4):
            self.check()
            if time.time() >= deadline:
                raise TimeoutError("Guest event deadline")
            try:
                timeout = 45 if event in ("workflow", "finish") else 12
                return request(config["endpoint"], token, body, timeout=min(timeout, deadline - time.time()))
            except urllib.error.HTTPError as error:
                error.close()
                if error.code < 500 and error.code not in (408, 429):
                    raise
            except (OSError, EOFError, http.client.IncompleteRead, json.JSONDecodeError):
                pass
            if attempt < 3:
                self.stop.wait(min(2 ** attempt, max(0, deadline - time.time())))
        raise RuntimeError("Guest event was not acknowledged")

    def heartbeat(self):
        try:
            while not self.stop.wait(15):
                self.send("heartbeat")
        except Exception:
            self.stop.set()


class Redactor:
    """Keep incomplete secret prefixes and UTF-8 characters across pipe reads."""
    def __init__(self, masks):
        self.values = sorted({v.encode() for v in masks if v}, key=len, reverse=True)
        starts = bytes({value[0] for value in self.values})
        self.first = re.compile(b"[" + re.escape(starts) + b"]") if starts else None
        self.longest = max((len(v) for v in self.values), default=0)
        self.pending = b""
        self.decoder = codecs.getincrementaldecoder("utf-8")("replace")

    def feed(self, data, final=False):
        data = self.pending + data
        self.pending = b""
        output = bytearray()
        pos = 0
        while self.first:
            match = self.first.search(data, pos)
            if not match:
                break
            i = match.start()
            output.extend(data[pos:i])
            if not final and len(data) - i < self.longest and any(
                len(v) > len(data) - i and v.startswith(data[i:]) for v in self.values
            ):
                self.pending = data[i:]
                pos = len(data)
                break
            secret = next((v for v in self.values if data.startswith(v, i)), None)
            if secret:
                output.extend(b"[REDACTED]")
                pos = i + len(secret)
            else:
                output.append(data[i])
                pos = i + 1
        output.extend(data[pos:])
        return self.decoder.decode(bytes(output), final).replace("\0", "\ufffd")


class Logs:
    def __init__(self, client, step, until=None):
        self.until = until
        self.client = client
        self.step = step
        self.entries = []
        self.size = 0
        self.last = time.monotonic()

    def write(self, stream, text):
        # Each entry fits the API's 8 KiB UTF-8 bound, including non-BMP characters.
        for i in range(0, len(text), 2048):
            piece = text[i:i + 2048]
            last = self.entries[-1] if self.entries else None
            if last and last["stream"] == stream and len(last["message"]) + len(piece) <= 2048:
                last["message"] += piece
            else:
                self.entries.append(dict(id=str(uuid.uuid4()), stream=stream, message=piece))
            self.size += len(piece.encode())
            if self.size >= 32768 or len(self.entries) == 16:
                self.flush()

    def flush(self):
        if self.entries:
            # Retry the original ordered entries and IDs until acknowledged.
            self.client.send("logs", until=self.until, step=self.step, entries=self.entries)
            self.entries.clear()
            self.size = 0
        self.last = time.monotonic()


def run_step(client, step, script, masks, recording_dir=None):
    client.check()
    logs = Logs(client, step)
    tail = b""
    env = os.environ.copy()
    env.pop("OPENCI_PR_COMMENT_TOKEN", None)
    env.pop("OPENCI_PR_COMMENT_URL", None)
    env.pop("OPENCI_PATROL_VIDEO_DIR", None)
    if recording_dir:
        env["OPENCI_PATROL_VIDEO_DIR"] = recording_dir
    comment_token = client.config.get("commentToken")
    if step == "run_workflow" and comment_token:
        env["OPENCI_PR_COMMENT_TOKEN"] = comment_token
        if "commentUrl" in client.config:
            env["OPENCI_PR_COMMENT_URL"] = client.config["commentUrl"]
        masks = [*masks, comment_token]
    with tempfile.TemporaryFile() as stdin, selectors.DefaultSelector() as selector:
        stdin.write(("{ :\n" + script + "\n} </dev/null\n").encode())
        stdin.seek(0)
        child = subprocess.Popen(
            ["/bin/bash", "-s"], stdin=stdin, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, start_new_session=True, env=env,
        )
        try:
            for stream in ("stdout", "stderr"):
                selector.register(getattr(child, stream), selectors.EVENT_READ, (stream, Redactor(masks)))
            while selector.get_map() or child.poll() is None:
                client.check()
                for key, _ in selector.select(0.25):
                    stream, redactor = key.data
                    chunk = os.read(key.fd, 8192)
                    if step == "checkout" and stream == "stdout":
                        tail = (tail + chunk)[-256:]
                    logs.write(stream, redactor.feed(chunk, final=not chunk))
                    if not chunk:
                        selector.unregister(key.fileobj)
                        key.fileobj.close()
                if time.monotonic() - logs.last >= 2:
                    logs.flush()
            logs.flush()
            code = child.wait()
            lines = tail.rstrip().splitlines()
            checkout_sha = lines[-1].decode("ascii", "replace") if lines else ""
            return (code if code >= 0 else 128 - code), checkout_sha
        finally:
            # Includes descendants that kept a pipe open after bash exited.
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            child.wait()
            child.stdout.close()
            child.stderr.close()


def finalized_mp4(video, length):
    # Android screenrecord writes the movie index when it stops. A partial
    # file can already have both an ftyp header and megabytes of video data.
    offset = 0
    boxes = set()
    # screenrecord produces a handful of top-level boxes.
    for _ in range(4096):
        if offset + 8 > length:
            return False
        video.seek(offset)
        header = video.read(8)
        if len(header) != 8:
            return False
        size = int.from_bytes(header[:4], "big")
        kind = header[4:]
        if offset == 0 and kind != b"ftyp":
            return False
        minimum = 8
        if size == 1:
            size = int.from_bytes(video.read(8), "big")
            minimum = 16
        elif size == 0:
            size = length - offset
        if size < minimum or size > length - offset:
            return False
        boxes.add(kind)
        offset += size
        if {b"moov", b"mdat"} <= boxes:
            return True
    return False


def recording_chunks(video, size, deadline):
    remaining = size
    while remaining > 0:
        if time.time() >= deadline:
            raise TimeoutError("Recording transfer deadline")
        chunk = video.read(min(256 * 1024, remaining))
        if not chunk:
            raise ValueError("Recording truncated")
        remaining -= len(chunk)
        yield chunk
    if video.read(1):
        raise ValueError("Recording changed")


def upload_recording(client, video, descriptor, deadline):
    digest = hashlib.md5()
    for chunk in recording_chunks(video, descriptor["size"], deadline):
        digest.update(chunk)
    descriptor["md5"] = base64.b64encode(digest.digest()).decode("ascii")
    upload = client.send("recording-upload", until=deadline, **descriptor)
    headers = {
        "Content-Type": "video/mp4", "Content-Length": str(descriptor["size"]),
        "Content-MD5": descriptor["md5"], "Cache-Control": "private, no-store",
        "x-goog-if-generation-match": "0", "x-goog-meta-file-name": descriptor["fileName"],
        "x-goog-meta-playback-id": upload["playbackId"],
    }
    for attempt in range(3):
        remaining = deadline - time.time()
        if remaining <= 0:
            raise TimeoutError("Recording transfer deadline")
        video.seek(0)
        chunks = recording_chunks(video, descriptor["size"], deadline)
        request = urllib.request.Request(upload["url"], data=chunks, method="PUT", headers=headers)
        try:
            with urllib.request.build_opener(NoRedirect).open(request, timeout=min(15, remaining)):
                break
        except urllib.error.HTTPError as error:
            error.close()
            if error.code == 412:
                # The first PUT may already have succeeded. The server verifies its MD5.
                break
            if attempt == 2 or (error.code < 500 and error.code not in (408, 429)):
                raise
        except (OSError, http.client.HTTPException):
            if attempt == 2:
                raise
    client.send("recording-saved", until=deadline, **descriptor)


def publish_recordings(client, root, logs, deadline):
    directory_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    slot = 0
    total = 0
    # Open relative to directory descriptors: a child of the workflow cannot
    # swap a checked path for a symlink between inspection and upload.
    root_fd = os.open(root, directory_flags)
    try:
        for capture in sorted(os.listdir(root_fd)):
            if not re.fullmatch(r"capture-[a-zA-Z0-9]+", capture):
                continue
            try:
                capture_fd = os.open(capture, directory_flags, dir_fd=root_fd)
            except OSError:
                logs.write("stderr", "OpenCI: Could not open Patrol recording directory.\n")
                continue
            try:
                names = sorted(name for name in os.listdir(capture_fd)
                               if re.fullmatch(r"patrol_[A-Za-z0-9_-]{1,244}\.mp4", name))
                if not names:
                    logs.write("stderr", "OpenCI: Patrol produced no recording for this invocation.\n")
                for name in names:
                    if slot >= 128 or time.time() >= deadline:
                        logs.write("stderr", "OpenCI: Patrol recording collection limit reached.\n")
                        return
                    ordinal = slot
                    slot += 1
                    try:
                        fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=capture_fd)
                        with os.fdopen(fd, "rb") as video:
                            info = os.fstat(fd)
                            if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or
                                    not 0 < info.st_size <= 512 * 1024 * 1024 or
                                    not finalized_mp4(video, info.st_size)):
                                raise ValueError("Invalid recording")
                            total += info.st_size
                            if total > 2 * 1024 ** 3:
                                logs.write("stderr", "OpenCI: Patrol recording byte limit reached.\n")
                                return
                            video.seek(0)
                            upload_recording(client, video, dict(slot=ordinal, fileName=name, size=info.st_size), deadline)
                    except Exception as error:
                        # HTTP exceptions can contain signed URLs. Only report safe diagnostics.
                        reason = type(error).__name__
                        if isinstance(error, urllib.error.HTTPError):
                            reason = f"HTTP {error.code}"
                        elif isinstance(error, ValueError):
                            reason = "invalid or unfinished MP4"
                        logs.write("stderr", f"OpenCI: Could not save Patrol recording {ordinal + 1} ({reason}).\n")
            finally:
                os.close(capture_fd)
    finally:
        os.close(root_fd)


def main(config):
    client = Client(config)
    pulse = threading.Thread(target=client.heartbeat, daemon=True)
    pulse.start()
    golden = config.get("golden", False)
    step = "update_goldens" if golden else "checkout"
    started = time.monotonic()
    try:
        try:
            token = config.pop("checkoutToken", None)
            masks = [config["controlToken"], config["logToken"]]
            code, sha = 0, ""
            if token:
                basic_auth = base64.b64encode(("x-access-token:" + token).encode()).decode()
                masks.extend([token, basic_auth])
                try:
                    code, sha = run_step(client, step, config.pop("checkout"), masks)
                finally:
                    request(config["revokeUrl"], token, method="DELETE")
            if code == 0 and golden:
                payload = client.send("golden-input")
                code, _ = run_step(client, step, payload["script"], masks + payload["masks"])
                if code == 0:
                    result = os.lstat(payload["resultPath"])
                    if not stat.S_ISREG(result.st_mode) or not 0 < result.st_size <= 64 * 1024 * 1024:
                        raise ValueError("Invalid golden result")
                    upload = client.send("golden-upload", size=result.st_size)
                    code, _ = run_step(client, step, upload["script"], masks + upload["masks"])
            elif code == 0:
                payload = client.send("workflow", checkoutSha=sha, durationMs=int((time.monotonic() - started) * 1000))
                step = "run_workflow"
                started = time.monotonic()
                # The run owns a disposable VM. Only this workflow can produce files here.
                try:
                    recordings = tempfile.mkdtemp(prefix="openci-patrol-")
                except OSError:
                    recordings = None
                try:
                    code, _ = run_step(client, step, payload["script"], payload["masks"] + masks, recordings)
                    deadline = min(time.time() + 240, client.deadline - 30)
                    logs = Logs(client, step, until=deadline)
                    try:
                        if recordings:
                            publish_recordings(client, recordings, logs, deadline)
                        else:
                            logs.write("stderr", "OpenCI: Could not create Patrol recording directory.\n")
                    except Exception:
                        logs.write("stderr", "OpenCI: Patrol recording collection failed.\n")
                    try:
                        logs.flush()
                    except Exception:
                        # A lost artifact warning must not replace the workflow exit code.
                        pass
                finally:
                    if recordings:
                        shutil.rmtree(recordings, ignore_errors=True)
        except Exception:
            # The server may already have advanced the phase when a response was lost.
            client.send("abort")
            return
        client.send("finish", step=step, exitCode=code, durationMs=int((time.monotonic() - started) * 1000))
    finally:
        client.stop.set()
        pulse.join(timeout=1)


if __name__ == "__main__":
    with sys.stdin as config_file:
        config = json.load(config_file)
    main(config)
