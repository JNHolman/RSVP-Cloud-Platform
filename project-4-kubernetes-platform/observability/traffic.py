"""Synthetic request generator. Runs inside a lab pod; no real user data."""
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

mode = sys.argv[1]
if mode not in ("normal", "fault", "outage", "recovered"):
    raise SystemExit("invalid traffic mode")

def sample(url, expected):
    start = time.monotonic()
    try:
        response = urllib.request.urlopen(url, timeout=4)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        payload = json.load(response)
        status = response.status
        trace_id = response.headers.get("X-Lab-Trace-ID", "")
    elapsed = time.monotonic() - start
    assert re.fullmatch(r"[0-9a-f]{32}", trace_id) and int(trace_id, 16)
    assert status == expected, status
    assert payload == ({"reservations": [{"id": 1, "event": "Portfolio rehearsal"}]}
                       if expected == 200 else {"error": "reservations unavailable"}), payload
    assert elapsed < 3, elapsed
    return {"status": status, "trace_id": trace_id, "elapsed_seconds": elapsed,
            "timestamp": time.time()}

def produce(url, expected, count):
    rows = []
    for i in range(count):
        if i:
            time.sleep(1)
        rows.append(sample(url, expected))
    return rows

if mode == "fault":
    # Separate loopback-only process of the exact original application, with
    # the existing missing-fixture failure. No live Deployment modification.
    environ = dict(os.environ, FIXTURE_DB="/app/nonexistent-telemetry-test.sqlite",
                   POD_NAME=os.environ["POD_NAME"] + "-fault")
    child = subprocess.Popen(["gunicorn", "telemetry:app", "-b", "127.0.0.1:18080",
                              "--workers", "1"], env=environ,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(30):
            if child.poll() is not None:
                raise RuntimeError("fault process unexpectedly exited")
            try:
                with urllib.request.urlopen("http://127.0.0.1:18080/health", timeout=1) as response:
                    if response.status == 200:
                        break
            except OSError:
                time.sleep(1)
        else:
            raise RuntimeError("fault process not ready")
        samples = produce("http://127.0.0.1:18080/api/reservations", 503, 32)
    finally:
        child.terminate()
        try:
            child.wait(timeout=10)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()
else:
    # Use pod-local requests so every replica is proven independently.
    samples = produce("http://127.0.0.1:8080/api/reservations", 200,
                      {"normal": 22, "outage": 8, "recovered": 8}[mode])
assert len({s["trace_id"] for s in samples}) == len(samples)
print(json.dumps({"pod": os.environ["POD_NAME"], "mode": mode, "samples": samples}))
