"""Guard against false positive Hubble flow acceptance."""
from pathlib import Path
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from check_hubble import matching_flows

PROBE = dict(source_namespace="rsvp-policy-probes", source_pod="outside",
             source_ip="10.244.1.5", source_port=43219,
             target_namespace="rsvp-lab", target_pod="app-a",
             target_ip="10.244.2.3", target_port=8080,
             outcome="timeout", expected="timeout", direction="INGRESS",
             enforcement_node="worker2")


def record():
    return {"flow": {"time": "2026-12-22T15:00:00Z", "node_name": "worker2",
                     "source": {"namespace": "rsvp-policy-probes", "pod_name": "outside"},
                     "destination": {"namespace": "rsvp-lab", "pod_name": "app-a"},
                     "IP": {"source": "10.244.1.5", "destination": "10.244.2.3"},
                     "l4": {"TCP": {"source_port": 43219, "destination_port": 8080}},
                     "verdict": "DROPPED", "traffic_direction": "INGRESS",
                     "drop_reason_desc": "POLICY_DENIED", "l7": {"secret": "not exported"}}}


def test_exact_drop_is_sanitized():
    rows = matching_flows([record()], PROBE)
    assert len(rows) == 1 and "l7" not in rows[0]
    assert rows[0]["drop_reason_desc"] == "POLICY_DENIED"


def test_cluster_qualified_node_name():
    r = record()
    r["flow"]["node_name"] = "default/worker2"
    assert matching_flows([r], PROBE)[0]["node_name"] == "default/worker2"


def test_exact_forwarded():
    r = record()
    r["flow"].update(verdict="FORWARDED", drop_reason_desc=None)
    probe = {**PROBE, "outcome": "connected", "expected": "connected"}
    assert matching_flows([r], probe)[0]["verdict"] == "FORWARDED"


@pytest.mark.parametrize("mutate", [
    lambda f: f.update(verdict="FORWARDED"),
    lambda f: f.update(drop_reason_desc="UNKNOWN"),
    lambda f: f.update(traffic_direction="EGRESS"),
    lambda f: f.update(node_name="worker1"),
    lambda f: f.update(time=""),
    lambda f: f["source"].update(namespace="rsvp-lab"),
    lambda f: f["source"].update(pod_name="other"),
    lambda f: f["destination"].update(namespace="other"),
    lambda f: f["destination"].update(pod_name="other"),
    lambda f: f["IP"].update(source="10.244.1.6"),
    lambda f: f["IP"].update(destination="10.244.2.4"),
    lambda f: f["l4"]["TCP"].update(source_port=43220),
    lambda f: f["l4"]["TCP"].update(destination_port=8081),
])
def test_unrelated_or_wrong_flow_never_passes(mutate):
    r = record()
    mutate(r["flow"])
    with pytest.raises(ValueError):
        matching_flows([r], PROBE)


def test_no_flow_never_passes():
    with pytest.raises(ValueError):
        matching_flows([], PROBE)


def test_mismatched_probe_outcome_never_passes():
    with pytest.raises(ValueError):
        matching_flows([record()], {**PROBE, "outcome": "connected"})


def test_exact_telemetry_port_required():
    r = record()
    probe = {**PROBE, "target_port": 4318}
    with pytest.raises(ValueError):
        matching_flows([r], probe)
    r["flow"]["l4"]["TCP"]["destination_port"] = 4318
    assert matching_flows([r], probe)[0]["TCP"]["destination_port"] == 4318
