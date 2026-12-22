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
