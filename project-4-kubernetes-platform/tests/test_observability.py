import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "observability"))
from check_trace import match_trace
from check_metrics import number

TRACE = "1234567890abcdef1234567890abcdef"
LOG = f"""
ResourceSpans #0
Resource attributes:
     -> service.name: Str(rsvp-reservation)
     -> service.instance.id: Str(reservation-gitops-a)
ScopeSpans #0
Span #0
    Trace ID       : {TRACE}
    Parent ID      :
    ID             : 0987654321abcdef
    Name           : GET /api/reservations
Attributes:
     -> http.route: Str(/api/reservations)
     -> http.response.status_code: Int(200)
"""


def test_trace_exact_and_sanitized():
    result = match_trace(LOG, TRACE, "reservation-gitops-a")
    assert result["trace_id"] == TRACE and result["span_id"] == "0987654321abcdef"
    assert result["status"] == 200


@pytest.mark.parametrize("log", [
    LOG.replace(TRACE, "0" * 32),
    LOG.replace("reservation-gitops-a", "reservation-gitops-b"),
    LOG.replace("Int(200)", "Int(503)"),
    LOG.replace("/api/reservations", "/health"),
    LOG.replace("rsvp-reservation", "other"),
])
def test_wrong_trace_never_passes(log):
    with pytest.raises(ValueError):
        match_trace(log, TRACE, "reservation-gitops-a")


@pytest.mark.parametrize("vector", [[], [{"value": [1, "NaN"]}], [{"value": [1, "Inf"]}]])
def test_invalid_query_never_passes(vector):
    with pytest.raises(AssertionError):
        number(vector)
