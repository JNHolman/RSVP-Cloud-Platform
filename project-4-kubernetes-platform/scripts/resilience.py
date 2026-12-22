"""Measured failure recovery for the isolated Project 4 kind run."""
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import time

APP = "reservation-gitops"
NS = "rsvp-gitops"
FIXTURE = "/app/demo.sqlite"
FAULT = "/app/nonexistent-phase6.sqlite"
SERVICE = f"http://{APP}.{NS}.svc.cluster.local:8080/api/reservations"
LOCAL = "http://127.0.0.1:8080/api/reservations"


def command(*args, timeout=30, input_text=None):
    return subprocess.run(args, input=input_text, text=True, check=True,
                          capture_output=True, timeout=timeout).stdout.strip()


def kube(*args, timeout=30):
    return command("kubectl", "--request-timeout=10s", *args, timeout=timeout)


def get(*args):
    return json.loads(kube(*args, "-o", "json"))


def node_ready(node):
    return next((c["status"] for c in node["status"]["conditions"]
                 if c["type"] == "Ready"), "Unknown")


def snapshot():
    nodes = get("get", "nodes")["items"]
    pods = get("-n", NS, "get", "pods", "-l", f"app.kubernetes.io/instance={APP}")["items"]
    service = get("-n", NS, "get", "service", APP)
    slices = get("-n", NS, "get", "endpointslices", "-l",
                 f"kubernetes.io/service-name={APP}")["items"]
    return {
        "timestamp": time.time(),
        "nodes": [{"name": n["metadata"]["name"], "ready": node_ready(n),
                   "unschedulable": n["spec"].get("unschedulable", False)}
                  for n in nodes],
        "pods": [{"name": p["metadata"]["name"], "uid": p["metadata"]["uid"],
                  "ip": p["status"].get("podIP"), "node": p["spec"].get("nodeName"),
                  "deleting": bool(p["metadata"].get("deletionTimestamp")),
                  "phase": p["status"]["phase"],
                  "ready": any(c["type"] == "Ready" and c["status"] == "True"
                               for c in p["status"].get("conditions", [])),
                  "image": p["spec"]["containers"][0]["image"],
                  "fixture": next((e.get("value") for e in p["spec"]["containers"][0]["env"]
                                   if e["name"] == "FIXTURE_DB"), None)}
                 for p in pods],
        "endpoints": [{"uid": e.get("targetRef", {}).get("uid"),
                       "name": e.get("targetRef", {}).get("name"),
                       "namespace": e.get("targetRef", {}).get("namespace"),
                       "kind": e.get("targetRef", {}).get("kind"),
                       "addresses": e["addresses"],
                       "ready": e.get("conditions", {}).get("ready"),
                       "serving": e.get("conditions", {}).get("serving"),
                       "terminating": e.get("conditions", {}).get("terminating"),
                       "owned": (s["metadata"]["namespace"] == NS and
                                 s["addressType"] == "IPv4" and
                                 any(o.get("kind") == "Service" and o.get("uid") == service["metadata"]["uid"]
                                     and o.get("controller") is True
                                     for o in s["metadata"].get("ownerReferences", [])))}
                      for s in slices for e in s["endpoints"]]
    }


def ready_members(state, image, excluded=()):
    nodes = {n["name"] for n in state["nodes"] if n["ready"] == "True"}
    return [p for p in state["pods"] if p["ready"] and not p["deleting"]
            and p["phase"] == "Running" and p["node"] in nodes
            and p["node"] not in excluded and p["image"] == image
            and p["fixture"] == FIXTURE and p["ip"]]


def healthy(state, image, excluded=()):
    members = ready_members(state, image, excluded)
    active = [p for p in state["pods"] if not p["deleting"]]
    if len(members) != 2 or len(active) != 2 or len({p["node"] for p in members}) != 2:
        return False
    endpoints = [e for e in state["endpoints"] if e["ready"] is True]
    if len(endpoints) != 2:
        return False
    if not all(e["owned"] and e["serving"] is True and e["terminating"] is False
               and e["namespace"] == NS and e["kind"] == "Pod" for e in endpoints):
        return False
    expected = {(p["uid"], p["name"], (p["ip"],)) for p in members}
    actual = {(e["uid"], e["name"], tuple(e["addresses"])) for e in endpoints}
    return actual == expected


REQUEST = """
import json, sys, time, urllib.request, urllib.error
start=time.monotonic()
status=None
match=False
trace_id=None
try:
    try:
        response=urllib.request.urlopen(sys.argv[1],timeout=2)
    except urllib.error.HTTPError as error:
        response=error
    with response:
        status=response.status
        trace_id=response.headers.get("X-Lab-Trace-ID")
        match=json.load(response)==({"reservations":[{"id":1,"event":"Portfolio rehearsal"}]}
                  if status==200 else {"error":"reservations unavailable"} if status==503 else {})
except (OSError, ValueError):
    pass
print(json.dumps({"status":status,"fixture_matches":match,"seconds":time.monotonic()-start,"trace_id":trace_id}))
"""


def sample(pod, url=SERVICE):
    start = time.time()
    try:
        result = json.loads(kube("-n", NS, "exec", pod, "--", "python", "-c", REQUEST, url, timeout=12))
    except (subprocess.SubprocessError, ValueError):
        result = {"status": None, "fixture_matches": False, "seconds": None}
    return dict(result, pod=pod, started_at=start, completed_at=time.time())


def successful(row, status=200):
    return (row["status"] == status and row["fixture_matches"] is True
            and isinstance(row["seconds"], (int, float))
            and math.isfinite(row["seconds"]) and 0 <= row["seconds"] < 3)


def app_status():
    obj = get("-n", "argocd", "get", "application", APP)["status"]
    operation = obj.get("operationState", {})
    return {"revision": obj.get("sync", {}).get("revision"),
            "sync": obj.get("sync", {}).get("status"),
            "health": obj.get("health", {}).get("status"),
            "operation": operation.get("phase"),
            "operation_revision": operation.get("syncResult", {}).get("revision"),
            "automated": operation.get("operation", {}).get("initiatedBy", {}).get("automated"),
            "conditions": [c["type"] for c in obj.get("conditions", [])]}


def converged(status, revision):
    return (status["revision"] == revision == status["operation_revision"]
            and status["sync"] == "Synced" and status["health"] == "Healthy"
            and status["operation"] == "Succeeded" and status["automated"] is True
            and "ComparisonError" not in status["conditions"])


def poll(check, limit, interval=2):
    deadline = time.monotonic() + limit
    while True:
        result = check()
        if result is not None:
            return result
        if time.monotonic() >= deadline:
            raise TimeoutError(f"Recovery gate exceeded {limit} seconds")
        time.sleep(interval)


def main():
    cluster = os.environ["CLUSTER_NAME"]
    image = os.environ["OBS_IMAGE"]
    if not re.fullmatch(r"rsvp-p4-\d+-\d+", cluster):
        raise ValueError("Unexpected lab cluster name")
    assert kube("config", "current-context") == f"kind-{cluster}"
    assert re.fullmatch(r"rsvp-project4-observability:[a-f0-9]{40}", image)
    work = Path(os.environ["RUNNER_TEMP"]) / f"{cluster}-gitops" / "work"
    bare = work.parent / "repos" / "desired.git"
    values = work / "chart" / "values-runtime.yaml"
    evidence = Path(os.environ["EVIDENCE"]) / "resilience.json"
    original = json.loads((evidence.parent / "observability/gitops-final.json").read_text())["revision"]
    data = {"cluster": cluster, "phase5_revision": original}
    paused = None
    cordoned = False
    control_plane = f"{cluster}-control-plane"

    def save():
        evidence.write_text(json.dumps(data, indent=2) + "\n")

    def git(*args):
        return command("git", "-C", str(work), *args)

    def publish():
        revision = git("rev-parse", "HEAD")
        git("push", str(bare), "lab")
        kube("-n", "argocd", "annotate", "application", APP,
             "argocd.argoproj.io/refresh=hard", "--overwrite")
        return revision

    def wait_revision(revision):
        def check():
            status = app_status()
            state = snapshot()
            if converged(status, revision) and healthy(state, image):
                return {"gitops": status, "state": state}
            return None
        return poll(check, 240)

    def verified_pods(state):
        results = [sample(p["name"], LOCAL) for p in ready_members(state, image)]
        assert len(results) == 2 and all(map(successful, results)), results
        return results

    def recover(record, survivor, condition, limit):
        start = time.monotonic()
        def check():
            state = snapshot()
            row = sample(survivor)
            record["samples"].append(row)
            previous = record["observations"][-1] if record["observations"] else {}
            if any(state[k] != previous.get(k) for k in ("nodes", "pods", "endpoints")):
                record["observations"].append(state)
            if condition(state) and successful(row):
                return state
            save()
            return None
        result = poll(check, limit)
        record["poll_seconds"] = time.monotonic() - start
        return result

    try:
        assert git("rev-parse", "HEAD") == original
        assert converged(app_status(), original) and healthy(snapshot(), image)
        assert "resilience:" not in values.read_text()
        # Preserve the existing worker placement during the opt-in rollout.
        kube("cordon", control_plane)
        cordoned = True
        with values.open("a") as f:
            f.write("resilience:\n  enabled: true\n")
        git("add", "chart/values-runtime.yaml")
        git("commit", "-m", "Enable lab-only spare capacity and bounded eviction")
        enabled = publish()
        data["opt_in"] = wait_revision(enabled)
        initial = data["opt_in"]["state"]
        assert all(p["node"] != control_plane for p in ready_members(initial, image))
        save()

        # Pod replacement: distinct UID, unchanged survivor, exact ready endpoints.
        victim, survivor = ready_members(initial, image)
        record = data["pod_deletion"] = {"before": initial, "victim": victim,
                                         "samples": [sample(survivor["name"])], "observations": []}
        assert successful(record["samples"][0])
        tick = time.monotonic()
        record["trigger_at"] = time.time()
        kube("-n", NS, "delete", "pod", victim["name"], "--wait=false")
        record["after"] = recover(
            record, survivor["name"],
            lambda s: healthy(s, image) and
            victim["uid"] not in {p["uid"] for p in ready_members(s, image)} and
            survivor["uid"] in {p["uid"] for p in ready_members(s, image)}, 120)
        record["recovery_seconds"] = time.monotonic() - tick
        verified_pods(record["after"])
        save()
        print(f"Pod replacement: {record['recovery_seconds']:.2f}s", flush=True)

        # Real Git change: invalid SQLite fixture fails readiness and returns 503.
        record = data["faulty_release"] = {"before": snapshot()}
        assert healthy(record["before"], image)
        assert "fixturePath:" not in values.read_text()
        with values.open("a") as f:
            f.write(f"fixturePath: {FAULT}\n")
        git("add", "chart/values-runtime.yaml")
        git("commit", "-m", "Exercise missing-fixture rollout failure")
        tick = time.monotonic()
        record["fault_published_at"] = time.time()
        bad_revision = publish()
        record["fault_revision"] = bad_revision

        def observed_fault():
            state = snapshot()
            status = app_status()
            bad = [p for p in state["pods"] if p["fixture"] == FAULT
                   and p["phase"] == "Running" and not p["ready"] and not p["deleting"]]
            good = ready_members(state, image)
            if len(bad) != 1 or len(good) != 1 or status["revision"] != bad_revision:
                return None
            if status["health"] not in ("Progressing", "Degraded"):
                return None
            fault = sample(bad[0]["name"], LOCAL)
            live = sample(good[0]["name"])
            if not successful(fault, 503) or not successful(live):
                return None
            if {e["uid"] for e in state["endpoints"] if e["ready"] is True} != {good[0]["uid"]}:
                return None
            return {"state": state, "gitops": status, "fault_response": fault,
                    "healthy_service_response": live}
        record["observed"] = poll(observed_fault, 240)
        record["detection_seconds"] = time.monotonic() - tick
        save()
        print(f"Fault detection: {record['detection_seconds']:.2f}s", flush=True)
        git("revert", "--no-edit", bad_revision)
        tick = time.monotonic()
        record["revert_published_at"] = time.time()
        revert = publish()
        record["revert_revision"] = revert
        record["recovered"] = wait_revision(revert)
        verified_pods(record["recovered"]["state"])
        assert successful(sample(ready_members(record["recovered"]["state"], image)[0]["name"]))
        record["recovery_seconds"] = time.monotonic() - tick
        save()
        print(f"Git revert recovery: {record['recovery_seconds']:.2f}s", flush=True)

        # Freeze exactly one labelled kind worker. Kubernetes must evict and reschedule automatically.
        initial = snapshot()
        assert healthy(initial, image)
        members = ready_members(initial, image)
        dns = get("-n", "kube-system", "get", "pods", "-l", "k8s-app=kube-dns")["items"]
        dns_nodes = {p["spec"]["nodeName"] for p in dns
                     if any(c["type"] == "Ready" and c["status"] == "True"
                            for c in p["status"].get("conditions", []))}
        # Keep a ready DNS replica outside the failed worker; do not mistake a
        # simultaneous DNS outage for the reservation recovery measurement.
        candidates = [p for p in members if dns_nodes - {p["node"]}]
        assert candidates and all(p["node"] != control_plane for p in members)
        victim = candidates[0]
        survivor = next(p for p in members if p["uid"] != victim["uid"])
        node = victim["node"]
        kube("uncordon", control_plane)
        cordoned = False
        assert node in {f"{cluster}-worker", f"{cluster}-worker2"}
        labels = json.loads(command("docker", "inspect", "--format", "{{json .Config.Labels}}", node))
        assert labels.get("io.x-k8s.kind.cluster") == cluster
        assert labels.get("io.x-k8s.kind.role") == "worker"
        record = data["worker_failure"] = {"before": initial, "victim": victim,
                                           "samples": [sample(survivor["name"])], "observations": [],
                                           "ready_dns_nodes": sorted(dns_nodes)}
        assert successful(record["samples"][0])
        tick = time.monotonic()
        record["trigger_at"] = time.time()
        paused = node
        command("docker", "pause", node)
        assert command("docker", "inspect", "--format", "{{.State.Paused}}", node) == "true"

        def rescheduled(state):
            nonlocal record
            failed = next(n for n in state["nodes"] if n["name"] == node)
            if failed["ready"] != "True" and "node_detected_seconds" not in record:
                record["node_detected_seconds"] = time.monotonic() - tick
                record["node_detected"] = failed
            members = ready_members(state, image, (node,))
            return ("node_detected_seconds" in record and healthy(state, image, (node,))
                    and victim["uid"] not in {p["uid"] for p in members}
                    and survivor["uid"] in {p["uid"] for p in members}
                    and control_plane in {p["node"] for p in members})
        record["after"] = recover(record, survivor["name"], rescheduled, 240)
        record["recovery_seconds"] = time.monotonic() - tick
        assert command("docker", "inspect", "--format", "{{.State.Paused}}", node) == "true"
        record["paused_during_recovery"] = True
        verified_pods(record["after"])
        save()
        print(f"Worker loss and rescheduling: {record['recovery_seconds']:.2f}s", flush=True)
        command("docker", "unpause", node)
        paused = None
        record["unpaused_at"] = time.time()
        command("kubectl", "wait", "--for=condition=Ready", f"node/{node}", "--timeout=180s", timeout=200)
        # Restore original opt-in telemetry configuration and worker-only scheduling via Git revert.
        git("revert", "--no-edit", enabled)
        final_revision = publish()
        data["restored"] = wait_revision(final_revision)
        final = data["restored"]["state"]
        assert all(n["ready"] == "True" for n in final["nodes"])
        assert all(p["node"] != control_plane for p in ready_members(final, image))
        assert git("diff", original, final_revision, "--", "chart") == ""
        for component in ("collector", "prometheus", "grafana"):
            command("kubectl", "-n", "rsvp-observability", "rollout", "status",
                    f"deployment/{component}", "--timeout=180s", timeout=200)
        command("cilium", "status", "--wait", "--wait-duration", "5m", timeout=320)
        data["post_recovery_requests"] = verified_pods(final)
        # Check fresh traces for both restored replicas and live scrape health.
        obs = Path(__file__).resolve().parents[1] / "observability"
        sys.path.insert(0, str(obs))
        from check_trace import match_trace
        def traces():
            log = kube("-n", "rsvp-observability", "logs", "deployment/collector", "--since=2m")
            try:
                return [match_trace(log, r["trace_id"], r["pod"])
                        for r in data["post_recovery_requests"]]
            except (ValueError, KeyError, TypeError):
                return None
        data["post_recovery_traces"] = poll(traces, 45)
        forward = subprocess.Popen(["kubectl", "-n", "rsvp-observability", "port-forward",
                                    "--address", "127.0.0.1", "svc/prometheus", "19090:9090"],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            data["post_recovery_targets"] = json.loads(command(
                "python3", str(obs / "check_metrics.py"), "targets", timeout=105))
        finally:
            forward.terminate()
            try:
                forward.wait(timeout=5)
            except subprocess.TimeoutExpired:
                forward.kill()
                forward.wait()
        data["final_service"] = sample(ready_members(final, image)[0]["name"])
        assert successful(data["final_service"])
        data["final_git_history"] = git("log", "--format=%H %P %s", "--reverse").splitlines()
        data["final_revision"] = final_revision
        data["result"] = "PASS"
        save()
        print("Resilience gates passed; original Git content, two worker replicas, Cilium and monitoring restored.",
              flush=True)
    finally:
        # Never leave a worker frozen or the control plane cordoned if a gate fails.
        try:
            if paused is not None and command("docker", "inspect", "--format", "{{.State.Paused}}", paused) == "true":
                command("docker", "unpause", paused)
        finally:
            try:
                if cordoned:
                    kube("uncordon", control_plane)
            finally:
                save()


if __name__ == "__main__":
    main()
