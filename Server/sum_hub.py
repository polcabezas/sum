#!/usr/bin/env python3
"""sum. hub: the one place every device syncs to. Standard library only.

Each device PUTs its own snapshot and GETs everyone else's, so no device depends on another being on.
Listens on 127.0.0.1; `tailscale serve` adds HTTPS for the tailnet only.

  PUT /v1/devices/<id>   body: the device's sync bundle (JSON)  -> devices/<id>.json
  GET /v1/devices        ?exclude=<id>                          -> {"devices": [bundle, ...]}
  PUT /v1/brief          body: markdown                         -> brief.md
  GET /v1/timer          ?after=<version>&wait=<s>              -> {"version": n, "timer": {...} | null}
  PUT /v1/timer          body: {"base": n, "force": bool, "timer": {...}}
                         -> 200 with the new envelope, or 409 with the current one if the hub moved past `base`
  GET /v1/icons                                                 -> {"icons": {id: {"source": n, "hash": "..."}}}
  GET /v1/icons/<id>                                            -> PNG, its source in X-Icon-Source
  PUT /v1/icons/<id>     ?source=<n>  body: PNG                 -> 204, or 409 if the hub has one from as good a source
  GET /v1/health

The timer is the one running timer every device shares (see SharedTimer in SumCore). The hub keeps it opaque:
it only numbers changes and wakes waiting GETs, so a stop on one device reaches the others at once.
"""
import hashlib
import json
import os
import re
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

ROOT = Path(os.environ.get("SUM_HUB_DIR", Path.home() / "sum"))
DEVICES = ROOT / "devices"
PORT = int(os.environ.get("SUM_HUB_PORT", "8791"))
MAX_BODY = 64 * 1024 * 1024
DEVICE_ID = re.compile(r"^[A-Za-z0-9-]{1,64}$")
TIMER = ROOT / "timer.json"
MAX_WAIT = 55
ICONS = ROOT / "icons"
ICON_ID = re.compile(r"^[0-9a-f]{32}$")
MAX_ICON = 1024 * 1024


class Timer:
    """The shared timer: an envelope {"version", "timer"} on disk, and a condition GETs wait on."""

    def __init__(self) -> None:
        self.changed = threading.Condition()
        try:
            self.envelope = json.loads(TIMER.read_bytes())
        except (OSError, ValueError):
            self.envelope = {"version": 0, "timer": None}

    def wait(self, after: int, seconds: float) -> dict:
        with self.changed:
            self.changed.wait_for(lambda: self.envelope["version"] != after, timeout=seconds)
            return self.envelope

    def put(self, update: dict) -> tuple[int, dict]:
        with self.changed:
            if update.get("base") != self.envelope["version"] and not update.get("force"):
                return 409, self.envelope
            self.envelope = {"version": self.envelope["version"] + 1, "timer": update["timer"]}
            write_atomic(TIMER, json.dumps(self.envelope).encode())
            self.changed.notify_all()
            return 200, self.envelope


class Icons:
    """One icon per app or site, the same on every device: `<id>.<source>.png`. A better source replaces a worse one
    (2 is the app's own icon from a Mac, 1 one found online); otherwise the first stands."""

    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.index = {}
        for path in sorted(ICONS.glob("*.png")):
            icon_id, _, source = path.stem.partition(".")
            if ICON_ID.match(icon_id) and source.isdigit():
                self.index[icon_id] = {"source": int(source), "hash": hashlib.sha256(path.read_bytes()).hexdigest()}

    def path(self, icon_id: str, source: int) -> Path:
        return ICONS / f"{icon_id}.{source}.png"

    def all(self) -> bytes:
        with self.lock:
            return json.dumps({"icons": self.index}).encode()

    def get(self, icon_id: str) -> tuple[bytes, int] | None:
        with self.lock:
            entry = self.index.get(icon_id)
            return (self.path(icon_id, entry["source"]).read_bytes(), entry["source"]) if entry else None

    def put(self, icon_id: str, source: int, data: bytes) -> bool:
        with self.lock:
            old = self.index.get(icon_id)
            if old and old["source"] >= source:
                return False
            write_atomic(self.path(icon_id, source), data)
            self.index[icon_id] = {"source": source, "hash": hashlib.sha256(data).hexdigest()}
            if old:
                self.path(icon_id, old["source"]).unlink(missing_ok=True)
            return True


README = """# sum. data

Screen time from every Apple device (Mac mini, MacBook Pro, iPhone, iPad), synced by the sum. app.

- `devices/<device-id>.json`: one file per device, rewritten on every change. Each holds that device's
  `sessions` (app or website, `categoryID`, `startDate`/`endDate` in ISO 8601, `deviceKind`, `domain`,
  `windowTitle`, `isFocusSession`), plus the shared `categories` (id, name, `kind`) and labelling `rules`.
- Category kinds: work and learning are focus time; leisure is chosen rest; distraction is leisure during a
  focus entry or beside work on another device; neutral is system time and never costs points.
- Focus score (0-100): min(1, focus / goal) x (60 + 40 x deep share), less 3.5 x leisure hours squared, less
  15 x h + 5 x h squared for distraction (2 minutes added per interruption). `goals` holds the daily goal and its
  working days over time (4 hours, Monday to Friday, when missing). Sessions with `notWatching` don't count.
- `icons/`: the app and website icons every device shows (PNG, named by a hash). Nothing to analyse.
- `brief.md`: the latest one-page brief (score, trends against the previous period, insights).

To analyse: load every `devices/*.json`, concatenate `sessions`, join `categoryID` to `categories`.
Sessions from different devices can overlap in time.
"""


def write_atomic(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".tmp-")
    with os.fdopen(fd, "wb") as f:
        f.write(data)
    os.replace(tmp, path)


class Hub(BaseHTTPRequestHandler):
    server_version = "sum-hub/1"

    def reply(self, status: int, body: bytes = b"", content_type: str = "application/json", headers: dict | None = None) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def body(self) -> bytes | None:
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0 or length > MAX_BODY:
            self.reply(413 if length > MAX_BODY else 400)
            return None
        return self.rfile.read(length)

    def do_GET(self) -> None:
        url = urlparse(self.path)
        if url.path == "/v1/health":
            return self.reply(200, b'{"ok":true}')
        if url.path == "/v1/timer":
            query = parse_qs(url.query)
            try:
                after = int(query.get("after", ["-1"])[0])
                wait = min(float(query.get("wait", ["0"])[0]), MAX_WAIT)
            except ValueError:
                return self.reply(400)
            return self.reply(200, json.dumps(TIMER_STATE.wait(after, wait)).encode())
        if url.path == "/v1/icons":
            return self.reply(200, ICON_STORE.all())
        if url.path.startswith("/v1/icons/"):
            icon = ICON_STORE.get(url.path.removeprefix("/v1/icons/"))
            if icon is None:
                return self.reply(404)
            return self.reply(200, icon[0], "image/png", {"X-Icon-Source": str(icon[1])})
        if url.path == "/v1/devices":
            exclude = parse_qs(url.query).get("exclude", [""])[0]
            parts = [p.read_bytes() for p in sorted(DEVICES.glob("*.json")) if p.stem != exclude]
            return self.reply(200, b'{"devices":[' + b",".join(parts) + b"]}")
        self.reply(404)

    def do_PUT(self) -> None:
        url = urlparse(self.path)
        path = url.path
        if path.startswith("/v1/icons/"):
            icon_id = path.removeprefix("/v1/icons/")
            source = parse_qs(url.query).get("source", [""])[0]
            data = self.body()
            if data is None:
                return
            if not ICON_ID.match(icon_id) or source not in ("1", "2") or len(data) > MAX_ICON or not data.startswith(b"\x89PNG\r\n\x1a\n"):
                return self.reply(400)
            return self.reply(204 if ICON_STORE.put(icon_id, int(source), data) else 409)
        if path.startswith("/v1/devices/"):
            device_id = path.removeprefix("/v1/devices/")
            if not DEVICE_ID.match(device_id):
                return self.reply(400)
            data = self.body()
            if data is None:
                return
            try:
                json.loads(data)
            except ValueError:
                return self.reply(400)
            write_atomic(DEVICES / f"{device_id}.json", data)
            return self.reply(204)
        if path == "/v1/timer":
            data = self.body()
            if data is None:
                return
            try:
                update = json.loads(data)
                assert isinstance(update, dict) and isinstance(update.get("timer"), dict)
            except (ValueError, AssertionError):
                return self.reply(400)
            status, envelope = TIMER_STATE.put(update)
            return self.reply(status, json.dumps(envelope).encode())
        if path == "/v1/brief":
            data = self.body()
            if data is not None:
                write_atomic(ROOT / "brief.md", data)
                self.reply(204)
            return
        self.reply(404)

    def log_message(self, fmt: str, *args) -> None:
        if "/v1/timer" in self.path and self.command == "GET":
            return  # long polls: one per open device every minute
        print(f"{self.address_string()} {fmt % args}", flush=True)


TIMER_STATE: Timer
ICON_STORE: Icons


if __name__ == "__main__":
    DEVICES.mkdir(parents=True, exist_ok=True)
    TIMER_STATE = Timer()
    ICON_STORE = Icons()
    (ROOT / "README.md").write_text(README)
    print(f"sum. hub on 127.0.0.1:{PORT}, data in {ROOT}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Hub).serve_forever()
