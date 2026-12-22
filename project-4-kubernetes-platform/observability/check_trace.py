"""Confirm one exact server trace reached the Collector, retaining only safe fields."""
import json
import re
import sys


def match_trace(log, sample_id, pod):
    # The detailed debug exporter groups each span under its ResourceSpans.
    for resource in re.split(r"ResourceSpans #\d+", log)[1:]:
        head, *spans = re.split(r"\bSpan #\d+", resource)
        if not re.search(r"service\.name:\s+Str\(rsvp-reservation\)", head):
            continue
        if not re.search(r"service\.instance\.id:\s+Str\(" + re.escape(pod) + r"\)", head):
            continue
        for span in spans:
            trace = re.search(r"Trace ID\s*:\s*([a-f0-9]{32})", span)
            span_id = re.search(r"^\s*(?:Span )?ID\s*:\s*([a-f0-9]{16})\s*$", span, re.M)
            if (trace and trace.group(1) == sample_id and span_id
                    and re.search(r"Name\s*:\s*GET /api/reservations\s*$", span, re.M)
                    and re.search(r"http\.route:\s+Str\(/api/reservations\)", span)
                    and re.search(r"http\.response\.status_code:\s+Int\(200\)", span)):
                return {"trace_id": sample_id, "span_id": span_id.group(1),
                        "service_name": "rsvp-reservation", "service_instance": pod,
                        "name": "GET /api/reservations", "status": 200}
    raise ValueError("no matching Collector server span")


if __name__ == "__main__":
    sample = json.load(open(sys.argv[1]))
    print(json.dumps(match_trace(sys.stdin.read(), sample["samples"][-1]["trace_id"],
                                 sample["pod"])))
