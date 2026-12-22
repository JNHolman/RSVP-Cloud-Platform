"""Fail closed unless the fault Service has exactly its intended unready Pod endpoint."""
import json
import sys


def validate(snapshot, *, pod, pod_uid, pod_ip, service_uid, namespace="rsvp-lab"):
    if not all((pod, pod_uid, pod_ip, service_uid, namespace)):
        raise ValueError("Missing expected endpoint identity")
    slices = snapshot.get("items", [])
    if not slices:
        raise ValueError("No EndpointSlices for fault Service")
    endpoints = []
    for item in slices:
        metadata = item.get("metadata", {})
        if metadata.get("namespace") != namespace or metadata.get("labels", {}).get("kubernetes.io/service-name") != "reservation-fault":
            raise ValueError("EndpointSlice namespace or Service label mismatch")
        if not any(ref.get("kind") == "Service" and ref.get("name") == "reservation-fault"
                   and ref.get("uid") == service_uid and ref.get("controller") is True
                   for ref in metadata.get("ownerReferences", [])):
            raise ValueError("EndpointSlice is not controlled by the intended Service")
        if item.get("addressType") != "IPv4":
            raise ValueError("Unexpected EndpointSlice address type")
        endpoints.extend(item.get("endpoints", []))
    if len(endpoints) != 1:
        raise ValueError(f"Expected exactly one fault endpoint, observed {len(endpoints)}")
    endpoint = endpoints[0]
    target = endpoint.get("targetRef", {})
    if (target.get("kind"), target.get("namespace"), target.get("name"), target.get("uid")) != ("Pod", namespace, pod, pod_uid):
        raise ValueError("Endpoint does not reference the intended fault Pod")
    if endpoint.get("addresses") != [pod_ip]:
        raise ValueError("Endpoint address does not match fault Pod IP")
    conditions = endpoint.get("conditions", {})
    if any(conditions.get(key) is not False for key in ("ready", "serving", "terminating")):
        raise ValueError("Fault endpoint must be explicitly unready, non-serving and non-terminating")


if __name__ == "__main__":
    pod, pod_uid, pod_ip, service_uid = sys.argv[1:]
    try:
        validate(json.load(sys.stdin), pod=pod, pod_uid=pod_uid, pod_ip=pod_ip, service_uid=service_uid)
    except (ValueError, TypeError, AttributeError, KeyError) as exc:
        raise SystemExit(f"Fault EndpointSlice assertion failed: {exc}") from exc
    print("Verified exactly one EndpointSlice endpoint: intended fault Pod, explicitly unready/non-serving/non-terminating")
