#!/usr/bin/env python3
"""Measure process-cold desktop browser startup without capturing the desktop."""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
from queue import Empty, Queue
import statistics
import subprocess
from threading import Thread
import time


MARKERS = {
    "servo-startup bridge_load_start": "bridge_load_start",
    "servo-startup bridge_load_done": "bridge_load_done",
    "flutter_servo: rust bridge init": "bridge_load_start",
    "flutter_servo: rust bridge ready": "bridge_load_done",
    "servo-startup paint_start": "paint_start",
    "servo-startup paint_done": "paint_done",
    "linux runner received first Flutter frame": "flutter_shell_frame",
    "servo-startup flutter_shell_frame": "flutter_shell_frame",
    "Servo graphics vendor=": "servo_graphics_ready",
    "ffi session_new invoked": "servo_init_start",
    "rust session making rendering context current": "servo_context_ready",
    "ffi session_new success": "servo_init_done",
    "rust render loading pending content": "servo_navigation",
    "servo-startup document_request": "document_request",
    "servo-startup document_redirect": "document_redirect",
    "rust delegate load status HeadParsed": "head_parsed",
    "rust delegate load status Complete": "load_complete",
    "servo-startup texture_published": "texture_published",
    "servo-startup texture_acquired": "texture_acquired",
}
PHASES = (
    ("Process to Servo init", "launch", "servo_init_start"),
    ("Servo initialization", "servo_init_start", "servo_init_done"),
    ("Navigation to head parsed", "servo_navigation", "head_parsed"),
    ("Navigation to texture published", "servo_navigation", "texture_published"),
    ("Texture published to Flutter acquisition", "texture_published", "texture_acquired"),
    ("Process to Flutter acquisition", "launch", "texture_acquired"),
)
OPTIONAL_PHASES = (
    ("Native bridge loading", "bridge_load_start", "bridge_load_done"),
    ("First Servo paint", "paint_start", "paint_done"),
    ("Paint to texture publication", "paint_done", "texture_published"),
    ("Process to Flutter shell frame", "launch", "flutter_shell_frame"),
    ("Servo init to graphics ready", "servo_init_start", "servo_graphics_ready"),
    ("Main document request to head parsed", "document_request", "head_parsed"),
    ("Navigation to load complete", "servo_navigation", "load_complete"),
)


def measure(bundle, url, timeout, load_wait):
    env = dict(os.environ, FLUTTER_SERVO_START_URL=url,
               FLUTTER_SERVO_TRACE_STARTUP="1", FLUTTER_SERVO_EPHEMERAL="1")
    start = time.monotonic_ns()
    process = subprocess.Popen([str(bundle)], cwd=bundle.parent, env=env,
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               text=True, errors="replace")
    lines = Queue()

    def read():
        for line in process.stdout:
            lines.put((time.monotonic_ns(), line.rstrip()))
        lines.put((time.monotonic_ns(), None))

    reader = Thread(target=read, daemon=True)
    reader.start()
    marks = {"launch": 0}
    tail = []
    renderer = None
    transfer = "unknown"
    deadline = time.monotonic() + timeout
    try:
        # Windows can acquire the texture before the runner shows its window.
        # Keep reading until the shell marker arrives or the load deadline expires.
        expected = {"texture_acquired", "load_complete"}
        if os.name == "nt":
            expected.add("flutter_shell_frame")
        while not expected.issubset(marks):
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            try:
                timestamp, line = lines.get(timeout=remaining)
            except Empty:
                break
            if line is None:
                break
            tail = (tail + [line])[-15:]
            if "Servo graphics vendor=" in line:
                renderer = line[line.index("Servo graphics vendor="):]
            for needle, name in MARKERS.items():
                if needle in line:
                    first = name not in marks
                    marks.setdefault(name, (timestamp - start) / 1_000_000)
                    if name == "texture_acquired" and first:
                        mode = line.partition(needle)[2].strip()
                        if mode in ("shared", "upload"):
                            transfer = mode
                        deadline = time.monotonic() + load_wait
        missing = set(point for _, a, b in PHASES for point in (a, b)) - marks.keys()
        if missing:
            raise RuntimeError(f"Missing startup markers {sorted(missing)}:\n" + "\n".join(tail))
        return marks, renderer, transfer
    finally:
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
        reader.join()
        process.stdout.close()


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/":
            self.send_error(404)
            return
        body = b"<!doctype html><title>Startup fixture</title><h1>Servo startup</h1>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--url", help="Use a real website instead of the loopback fixture")
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--timeout", type=float, default=25)
    parser.add_argument("--load-wait", type=float, default=5,
                        help="Seconds to wait for load completion after the first texture")
    parser.add_argument("--trace", type=Path, help="Write trace JSON for Perfetto")
    args = parser.parse_args()
    if args.runs < 1 or args.timeout <= 0 or args.load_wait < 0:
        parser.error("expected positive --runs and --timeout and nonnegative --load-wait")
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            url = args.url or f"http://127.0.0.1:{server.server_port}/"
            results = [measure(args.binary.resolve(), url, args.timeout, args.load_wait)
                       for _ in range(args.runs)]
        finally:
            server.shutdown()
            worker.join()
    print(f"{args.runs} process-cold runs; milliseconds (median [min, max])")
    runs = [marks for marks, _, _ in results]
    for renderer in dict.fromkeys(renderer for _, renderer, _ in results if renderer):
        print(renderer)
    transfers = [mode for _, _, mode in results]
    for mode in sorted(set(transfers)):
        print(f"First texture: {mode} ({transfers.count(mode)}/{len(runs)})")
    for label, a, b in PHASES + OPTIONAL_PHASES:
        values = [run[b] - run[a] for run in runs if a in run and b in run]
        if values:
            print(f"{label}: {statistics.median(values):.1f} "
                  f"[{min(values):.1f}, {max(values):.1f}] ({len(values)}/{len(runs)})")
    if args.trace:
        events = []
        for i, run in enumerate(runs, 1):
            events.extend(
                dict(name=name, ph="i", s="t", pid=i, tid=1, ts=ms * 1000)
                for name, ms in run.items()
            )
        args.trace.write_text(json.dumps({"traceEvents": events}), encoding="utf-8")


if __name__ == "__main__":
    main()
