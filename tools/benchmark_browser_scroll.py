#!/usr/bin/env python3
"""Measure GTK browser texture delivery during scripted scrolling."""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import tempfile
from threading import Event, Thread
import time


PAGE = b"""<!doctype html><meta charset=utf-8>
<style>body{font:24px sans-serif;margin:0}p{margin:0;padding:32px}
p:nth-child(even){background:#183244;color:white}</style>
<script type=module>
for (let n=0; n<600; n++) {
  const row = document.createElement('p');
  row.textContent = 'Servo scroll benchmark / ' + n;
  document.body.append(row);
}
const start = performance.now();
let measuring = false;
let advances = 0;
let last = 0;
function tick() {
  const elapsed = performance.now() - start;
  scrollTo(0, elapsed * 2);
  if (!measuring && elapsed >= 1000) {
    measuring = true;
    fetch('/start');
  }
  const current = Math.round(scrollY);
  if (measuring && current > last) advances++;
  last = current;
  if (elapsed < 6000) requestAnimationFrame(tick);
  else fetch('/end?' + current + ',' + advances);
}
requestAnimationFrame(tick);
</script>"""


def measure(binary):
    done = Event()
    marks = {}

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            now = time.monotonic_ns() // 1000
            if self.path == '/start':
                marks['start'] = now
            elif self.path.startswith('/end?'):
                marks['end'] = now
                marks['scroll'], marks['advances'] = map(int, self.path.split('?')[1].split(','))
                done.set()
            self.send_response(200 if self.path == '/' else 204)
            self.send_header('Content-Type', 'text/html')
            self.end_headers()
            if self.path == '/':
                self.wfile.write(PAGE)

    with ThreadingHTTPServer(('127.0.0.1', 0), Fixture) as server, tempfile.TemporaryFile() as log:
        env = dict(os.environ, FLUTTER_SERVO_EPHEMERAL='1', FLUTTER_SERVO_TRACE_FRAMES='1',
                   FLUTTER_SERVO_START_URL=f'http://127.0.0.1:{server.server_port}/')
        with subprocess.Popen([str(binary.resolve())], env=env, stdout=log,
                              stderr=subprocess.STDOUT) as app:
            worker = Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                for _ in range(200):
                    if done.wait(0.1) or app.poll() is not None:
                        break
            finally:
                if app.poll() is None:
                    app.terminate()
                    try:
                        app.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        app.kill()
                server.shutdown()
                worker.join()
        log.seek(0)
        output = log.read().decode(errors='replace')
    if ('start' not in marks or marks.get('scroll', 0) < 11000
            or marks.get('advances', 0) < 2):
        raise RuntimeError('Scroll fixture did not finish:\n' + output[-1200:])
    frames = [(kind, int(t), int(cost)) for kind, t, cost in
              re.findall(r'servo-frame (tick|publish|shared|upload) (\d+) (\d+)', output)
              if marks['start'] <= int(t) < marks['end']]
    return frames, (marks['end'] - marks['start']) / 1e6, marks['advances']


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('binary', type=Path)
    parser.add_argument('--trace', type=Path, help='Perfetto trace JSON')
    args = parser.parse_args()
    frames, seconds, advances = measure(args.binary)
    print(f'Document: {advances / seconds:.1f} scroll advances/s')
    print('GTK frame-clock callbacks:', sum(kind == 'tick' for kind, _, _ in frames))
    for label, kinds in [('Producer', {'publish'}), ('Flutter', {'shared', 'upload'})]:
        samples = [(t, cost) for kind, t, cost in frames if kind in kinds]
        if len(samples) < 3:
            raise RuntimeError(f'Too few {label} samples; rebuild with frame tracing support')
        gaps = [(b[0] - a[0]) / 1000 for a, b in zip(samples, samples[1:])]
        p95 = statistics.quantiles(gaps, n=100, method='inclusive')[94]
        cost = statistics.median(c for _, c in samples) / 1000
        print(f'{label}: {len(samples)/seconds:.1f} frames/s, p95 gap {p95:.2f} ms, '
              f'median host work {cost:.2f} ms, gaps >25 ms: {sum(g > 25 for g in gaps)}')
    print('Texture transfers:', {k: sum(kind == k for kind, _, _ in frames)
                                 for k in ('shared', 'upload')})
    if args.trace:
        events = [dict(name=kind, ph='X', ts=t-cost, dur=cost, pid=1,
                       tid=1 if kind in ('tick', 'publish') else 2) for kind, t, cost in frames]
        args.trace.write_text(json.dumps({'traceEvents': events}), encoding='utf-8')


if __name__ == '__main__':
    main()
