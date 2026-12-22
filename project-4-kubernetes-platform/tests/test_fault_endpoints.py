"""Unit regression coverage for the exact fault EndpointSlice acceptance assertion."""
from copy import deepcopy
from pathlib import Path
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from check_fault_endpoints import validate

EXPECTED = dict(pod="fault-1", pod_uid="pod-uid", pod_ip="10.244.1.2", service_uid="svc-uid")


def snapshot():
    return {"items": [{
        "metadata": {"namespace": "rsvp-lab",
                     "labels": {"kubernetes.io/service-name": "reservation-fault"},
                     "ownerReferences": [{"kind": "Service", "name": "reservation-fault",
                                          "uid": "svc-uid", "controller": True}]},
        "addressType": "IPv4",
        "endpoints": [{
            "addresses": ["10.244.1.2"],
            "targetRef": {"kind": "Pod", "namespace": "rsvp-lab", "name": "fault-1", "uid": "pod-uid"},
            "conditions": {"ready": False, "serving": False, "terminating": False},
        }],
    }]}


def test_intended_non_serving_endpoint_passes():
    validate(snapshot(), **EXPECTED)


@pytest.mark.parametrize("mutation", [
    lambda s: s.update(items=[]),
    lambda s: s["items"][0].update(endpoints=[]),
    lambda s: s["items"][0]["metadata"].update(namespace="wrong"),
    lambda s: s["items"][0]["metadata"]["labels"].update({"kubernetes.io/service-name": "other"}),
    lambda s: s["items"][0]["metadata"]["ownerReferences"][0].update(uid="wrong"),
    lambda s: s["items"][0]["metadata"]["ownerReferences"][0].update(controller=False),
    lambda s: s["items"][0].update(addressType="IPv6"),
    lambda s: s["items"][0]["endpoints"][0].update(addresses=["10.244.1.3"]),
    lambda s: s["items"][0]["endpoints"][0]["targetRef"].update(uid="wrong"),
    lambda s: s["items"][0]["endpoints"][0]["targetRef"].update(name="wrong"),
    lambda s: s["items"][0]["endpoints"][0]["targetRef"].update(namespace="wrong"),
    lambda s: s["items"][0]["endpoints"][0]["conditions"].update(ready=True),
    lambda s: s["items"][0]["endpoints"][0]["conditions"].pop("ready"),
    lambda s: s["items"][0]["endpoints"][0]["conditions"].update(ready=None),
    lambda s: s["items"][0]["endpoints"][0]["conditions"].update(serving=True),
    lambda s: s["items"][0]["endpoints"][0]["conditions"].update(terminating=True),
    lambda s: s["items"][0]["endpoints"].append(deepcopy(s["items"][0]["endpoints"][0])),
    lambda s: s["items"].append(deepcopy(s["items"][0])),
])
def test_invalid_endpoint_never_passes(mutation):
    sample = snapshot()
    mutation(sample)
    with pytest.raises(ValueError):
        validate(sample, **EXPECTED)


from resilience import healthy, successful


def recovered_state():
    pods = [
        {"name": f"reservation-{i}", "uid": f"uid-{i}", "ip": f"10.244.{i}.2",
         "node": f"worker-{i}", "deleting": False, "phase": "Running",
         "ready": True, "image": "verified", "fixture": "/app/demo.sqlite"}
        for i in (1, 2)
    ]
    return {
        "nodes": [{"name": p["node"], "ready": "True"} for p in pods],
        "pods": pods,
        "endpoints": [{"uid": p["uid"], "name": p["name"], "namespace": "rsvp-gitops",
                       "kind": "Pod", "addresses": [p["ip"]], "ready": True,
                       "serving": True, "terminating": False, "owned": True}
                      for p in pods],
    }


def test_resilience_requires_exact_ready_pods_and_endpoints():
    assert healthy(recovered_state(), "verified")
    assert not healthy(recovered_state(), "verified", ("worker-1",))


@pytest.mark.parametrize("mutation", [
    lambda s: s["nodes"][0].update(ready="Unknown"),
    lambda s: s["pods"][0].update(deleting=True),
    lambda s: s["pods"][0].update(ready=False),
    lambda s: s["pods"][0].update(image="wrong"),
    lambda s: s["pods"][0].update(fixture="/missing"),
    lambda s: s["pods"][0].update(node="worker-2"),
    lambda s: s["endpoints"][0].update(ready=False),
    lambda s: s["endpoints"][0].update(serving=False),
    lambda s: s["endpoints"][0].update(owned=False),
    lambda s: s["endpoints"][0].update(terminating=True),
    lambda s: s["endpoints"][0].update(uid="wrong"),
    lambda s: s["endpoints"][0].update(addresses=["10.1.1.1"]),
    lambda s: s["endpoints"].append(deepcopy(s["endpoints"][0])),
])
def test_invalid_resilience_snapshot_never_passes(mutation):
    state = recovered_state()
    mutation(state)
    assert not healthy(state, "verified")


def test_resilience_request_requires_fixture_and_bounded_duration():
    row = {"status": 200, "fixture_matches": True, "seconds": 0.01}
    assert successful(row)
    assert not successful(dict(row, fixture_matches=False))
    assert not successful(dict(row, seconds=float("nan")))
    assert not successful(dict(row, seconds=3))
    assert successful(dict(row, status=503), 503)
