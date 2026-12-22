"""Correlate Hubble records to a specific lab TCP probe; emit only allowlisted fields."""
import json
from pathlib import Path
import sys


def matching_flows(records, probe):
    expected = probe["expected"]
    if expected not in {"connected", "timeout"} or probe["outcome"] != expected:
        raise ValueError("probe outcome does not match expectation")
    verdict = "FORWARDED" if expected == "connected" else "DROPPED"
    matches = []
    for record in records:
        flow = record.get("flow", {})
        src, dst = flow.get("source", {}), flow.get("destination", {})
        ips = flow.get("IP", {})
        tcp = flow.get("l4", {}).get("TCP", {})
        if not (
            flow.get("verdict") == verdict
            and (src.get("namespace"), src.get("pod_name")) == (probe["source_namespace"], probe["source_pod"])
            and (dst.get("namespace"), dst.get("pod_name")) == (probe["target_namespace"], probe["target_pod"])
            and ips.get("source") == probe["source_ip"]
            and ips.get("destination") == probe["target_ip"]
            and tcp.get("source_port") == probe["source_port"]
            and tcp.get("destination_port") == probe["target_port"] == 8080
            and flow.get("time") and flow.get("node_name")
        ):
            continue
        if expected == "timeout" and (
            flow.get("drop_reason_desc") != "POLICY_DENIED"
            or flow.get("traffic_direction") != probe["direction"]
            or flow["node_name"].rsplit("/", 1)[-1] != probe["enforcement_node"]
        ):
            continue
        matches.append({
            "time": flow["time"], "node_name": flow["node_name"],
            "verdict": verdict, "traffic_direction": flow.get("traffic_direction"),
            "drop_reason_desc": flow.get("drop_reason_desc"),
            "source": {"namespace": src["namespace"], "pod_name": src["pod_name"],
                       "ip": ips["source"], "identity": src.get("identity")},
            "destination": {"namespace": dst["namespace"], "pod_name": dst["pod_name"],
                            "ip": ips["destination"], "identity": dst.get("identity")},
            "TCP": {"source_port": tcp["source_port"], "destination_port": tcp["destination_port"]},
        })
    if not matches:
        raise ValueError("no exact Hubble verdict for probe")
    return matches


def main():
    probe_path, *paths = sys.argv[1:]
    with open(probe_path) as infile:
        probe = json.load(infile)
    records = (json.loads(line) for path in paths
               for line in Path(path).read_text().splitlines() if line.strip())
    print(json.dumps(matching_flows(records, probe), indent=2))


if __name__ == "__main__":
    main()
