"""One disposable build. The launcher supplies credentials on an anonymous fd."""
import base64
import codecs
import http.client
import json
import os
import re
import selectors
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

    def send(self, event, **fields):
        config = self.config
        message = dict(fields, event=event, jobId=config["jobId"], dispatchId=config["dispatchId"])
        body = json.dumps(message).encode()
        token = config["logToken" if event == "logs" else "controlToken"]
        for attempt in range(4):
            self.check()
            try:
                timeout = 45 if event in ("workflow", "finish") else 12
                return request(config["endpoint"], token, body, timeout=min(timeout, self.deadline - time.time()))
            except urllib.error.HTTPError as error:
                error.close()
                if error.code < 500 and error.code not in (408, 429):
                    raise
            except (OSError, EOFError, http.client.IncompleteRead, json.JSONDecodeError):
                pass
            if attempt < 3:
                self.stop.wait(2 ** attempt)
        raise RuntimeError("Guest event was not acknowledged")

    def heartbeat(self):
        try:
            while not self.stop.wait(15):
                self.send("heartbeat")
        except Exception:
            self.stop.set()


class Redactor:
    """Keep incomplete secret prefixes and UTF-8 characters across pipe reads."""
    def __init__(self, masks, url_prefix=None):
        self.url_prefix = url_prefix.encode() if url_prefix else None
        self.in_url = False
        if url_prefix:
            masks = [*masks, url_prefix]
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
            # Drop the entire signed URL even when its signature arrives in
            # a later read. Never buffer an unbounded line waiting for its end.
            if self.in_url:
                end = re.search(rb"""[\s"'<>]""", data[pos:])
                if not end:
                    pos = len(data)
                    break
                pos += end.start()
                self.in_url = False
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
                self.in_url = secret == self.url_prefix
                pos = i + len(secret)
            else:
                output.append(data[i])
                pos = i + 1
        output.extend(data[pos:])
        return self.decoder.decode(bytes(output), final).replace("\0", "\ufffd")


class Logs:
    def __init__(self, client, step):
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
            self.client.send("logs", step=self.step, entries=self.entries)
            self.entries.clear()
            self.size = 0
        self.last = time.monotonic()


def run_step(client, step, script, masks, cache=None):
    client.check()
    logs = Logs(client, step)
    tail = b""
    env = os.environ.copy()
    env.pop("OPENCI_PR_COMMENT_TOKEN", None)
    env.pop("OPENCI_PR_COMMENT_URL", None)
    env.pop("OPENCI_CACHE_TOKEN", None)
    env.pop("OPENCI_CACHE_URL", None)
    if step == "run_workflow" and cache:
        env["OPENCI_CACHE_TOKEN"] = cache["token"]
        env["OPENCI_CACHE_URL"] = cache["url"]
        masks = [*masks, cache["token"], cache["url"]]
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
                redactor = Redactor(masks, cache.get("redactPrefix") if cache else None)
                selector.register(getattr(child, stream), selectors.EVENT_READ, (stream, redactor))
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
                code, _ = run_step(client, step, payload["script"], payload["masks"] + masks,
                                   cache=payload.get("cache"))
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
