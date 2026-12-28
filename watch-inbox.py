#!/usr/bin/env python3
"""Inbox watcher for rtorrent: load new .torrent files via SCGI.

rtorrent 0.16.x has no native watch-directory feature, so this polls a
directory for *.torrent files and loads each one into a running
rtorrent over its SCGI socket (unix socket, no TCP exposure). rtorrent's
SCGI speaks XML-RPC or JSON-RPC only (the old raw command-string
interface is gone); we use JSON-RPC, auto-detected from the leading
'{'. params[0] is the RPC target ("" = none), the rest are command
args — so loading is method "load.start", params ["", "/abs/path"].

load.start is ASYNCHRONOUS: it queues the load and returns success
before the bencode is parsed, so a success response does not mean the
torrent loaded. The watcher therefore verifies: after each load it
polls view.size (--view, default "main") until the count increases.
Confirmed -> the file is moved to --loaded (default ~/rtorrent/loaded,
timestamped on name collision). Unconfirmed or unreachable -> the file
stays in the inbox and is retried on the next sweep. A permanently
bad file will keep failing verification; remove it by hand (rtorrent
logs the parse error).

Files modified within --settle seconds are skipped (so a file still
being copied into the inbox is not loaded half-written).

Polling only — no inotify dependency. Defaults match the production
rtorrent.rc: inbox ~/rtorrent/start, socket ~/rtorrent/scgi.sock,
downloads land in directory.default (~/rtorrent/work).

If rtorrent runs in a container (the OCI image), the path rtorrent sees
differs from this host's — map the inbox with --remote-inbox (e.g.
--remote-inbox /root/rtorrent/start) so load.start gets an openable path.

Run under systemd (see README "Watching the inbox") or by hand:

    ./watch-inbox.py --once          # single sweep
    ./watch-inbox.py                 # daemon loop, 5s interval
"""

import argparse
import json
import shutil
import socket
import sys
import time
from datetime import datetime
from pathlib import Path


def scgi_rpc(sock_path: str, method: str, *args: str, timeout: float = 10.0) -> dict:
    """One JSON-RPC call over rtorrent's SCGI unix socket.

    Wire format: netstring-encoded header block ("CONTENT_LENGTH\\0<n>\\0"),
    then the body. Returns the parsed response dict; raises RuntimeError
    on a JSON-RPC error response or an unparsable reply.
    """
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method,
                      "params": ["", *args]}).encode()
    headers = b"CONTENT_LENGTH\0" + str(len(body)).encode() + b"\0"
    request = f"{len(headers)}:".encode() + headers + b"," + body

    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        s.connect(sock_path)
        s.sendall(request)
        chunks = []
        try:
            while True:
                b = s.recv(65536)
                if not b:
                    break
                chunks.append(b)
        except socket.timeout:
            pass

    raw = b"".join(chunks)
    start = raw.find(b"{")
    if start < 0:
        raise RuntimeError(f"no JSON response from {sock_path}: {raw[:120]!r}")
    resp = json.loads(raw[start:])
    if "error" in resp:
        raise RuntimeError(f"rpc error: {resp['error']}")
    return resp


def rpc_view_size(scgi: Path, view: str) -> int:
    resp = scgi_rpc(str(scgi), "view.size", view)
    try:
        return int(resp.get("result"))
    except (TypeError, ValueError):
        return 0


def wait_loaded(scgi: Path, view: str, before: int, timeout: float) -> bool:
    """Poll until the view's visible count exceeds `before`."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        time.sleep(0.5)
        if rpc_view_size(scgi, view) > before:
            return True
    return False


def unique_dest(dest: Path) -> Path:
    if not dest.exists():
        return dest
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    return dest.with_name(f"{dest.stem}.{stamp}{dest.suffix}")


def sweep(inbox: Path, scgi: Path, loaded: Path, settle: float,
          view: str, verify_timeout: float, remote_inbox: str | None = None) -> None:
    try:
        count = rpc_view_size(scgi, view)
    except (OSError, RuntimeError) as e:
        print(f"rtorrent unreachable: {e}", file=sys.stderr, flush=True)
        return

    for f in sorted(inbox.glob("*.torrent")):
        try:
            st = f.stat()
        except FileNotFoundError:
            continue  # moved away between glob and stat
        if time.time() - st.st_mtime < settle:
            continue  # still being copied in
        try:
            # The path must be valid in rtorrent's OWN filesystem
            # namespace — for a containerized rtorrent that is the
            # container-side path, not this host's (--remote-inbox).
            load_path = (f"{remote_inbox.rstrip('/')}/{f.name}"
                         if remote_inbox else str(f))
            scgi_rpc(str(scgi), "load.start", load_path)
            if not wait_loaded(scgi, view, count, verify_timeout):
                raise RuntimeError(
                    f"load not confirmed within {verify_timeout:g}s "
                    "(corrupt torrent? see rtorrent log)")
            count = rpc_view_size(scgi, view)  # resync
        except (OSError, RuntimeError) as e:
            print(f"retry later: {f.name}: {e}", file=sys.stderr, flush=True)
            continue
        dest = unique_dest(loaded / f.name)
        shutil.move(str(f), str(dest))
        print(f"loaded {f.name} -> {dest}", flush=True)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--inbox", default="~/rtorrent/start",
                    help="directory to watch (default: %(default)s)")
    ap.add_argument("--scgi", default="~/rtorrent/scgi.sock",
                    help="rtorrent SCGI unix socket (default: %(default)s)")
    ap.add_argument("--remote-inbox", default=None,
                    help="inbox path as rtorrent sees it — set when "
                         "rtorrent runs in a container (e.g. "
                         "/root/rtorrent/start); default: same as --inbox")
    ap.add_argument("--loaded", default="~/rtorrent/loaded",
                    help="where processed files go (default: %(default)s)")
    ap.add_argument("--view", default="main",
                    help="rtorrent view whose size confirms loads "
                         "(default: %(default)s)")
    ap.add_argument("--interval", type=float, default=5.0,
                    help="sweep interval in seconds (default: %(default)s)")
    ap.add_argument("--settle", type=float, default=2.0,
                    help="skip files modified within this many seconds "
                         "(default: %(default)s)")
    ap.add_argument("--verify-timeout", type=float, default=15.0,
                    help="seconds to wait for a load to be confirmed "
                         "(default: %(default)s)")
    ap.add_argument("--once", action="store_true",
                    help="do a single sweep and exit")
    args = ap.parse_args()

    inbox = Path(args.inbox).expanduser()
    scgi = Path(args.scgi).expanduser()
    loaded = Path(args.loaded).expanduser()

    inbox.mkdir(parents=True, exist_ok=True)
    loaded.mkdir(parents=True, exist_ok=True)

    print(f"watching {inbox} (socket {scgi}, interval {args.interval}s"
          + (f", remote inbox {args.remote_inbox}" if args.remote_inbox else "")
          + ")", flush=True)
    while True:
        sweep(inbox, scgi, loaded, args.settle, args.view,
              args.verify_timeout, args.remote_inbox)
        if args.once:
            break
        time.sleep(args.interval)


if __name__ == "__main__":
    main()