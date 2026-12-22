"""Optional lab-only instrumentation of the existing Flask application.

One Gunicorn worker per pod; no preload. Never record payloads, headers,
query strings, reservation identifiers, exception details or peer addresses.
"""
import os
import time

from flask import g, request
from opentelemetry import trace
from opentelemetry.exporter.otlp.proto.http.metric_exporter import OTLPMetricExporter
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry.sdk.metrics import MeterProvider
from opentelemetry.sdk.metrics.export import PeriodicExportingMetricReader
from opentelemetry.sdk.metrics.view import ExplicitBucketHistogramAggregation, View
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.trace import SpanKind, Status, StatusCode

from app import app

# Fixed endpoint; no externally supplied destinations. The only permitted
# egress is the Collector's OTLP HTTP port and existing DNS/peer traffic.
endpoint = "http://collector.rsvp-observability.svc.cluster.local:4318"
resource = Resource({"service.name": "rsvp-reservation",
                     "service.instance.id": os.environ["POD_NAME"]})
traces = TracerProvider(resource=resource)
traces.add_span_processor(BatchSpanProcessor(
    OTLPSpanExporter(endpoint=endpoint + "/v1/traces", timeout=2),
    max_queue_size=256, max_export_batch_size=64, schedule_delay_millis=1000,
    export_timeout_millis=2000))
meter_provider = MeterProvider(
    resource=resource,
    metric_readers=[PeriodicExportingMetricReader(
        OTLPMetricExporter(endpoint=endpoint + "/v1/metrics", timeout=2),
        export_interval_millis=2000, export_timeout_millis=2000)],
    views=[View(instrument_name="rsvp_http_request_duration",
                aggregation=ExplicitBucketHistogramAggregation(
                    boundaries=[0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2, 5]))])
meter = meter_provider.get_meter("rsvp.project4")
requests = meter.create_counter("rsvp_http_requests")
duration = meter.create_histogram("rsvp_http_request_duration", unit="s")
tracer = traces.get_tracer("rsvp.project4")


@app.before_request
def begin_telemetry():
    # Probe traffic is excluded from application transaction SLIs.
    if request.url_rule is None or request.url_rule.rule != "/api/reservations":
        return
    if request.user_agent.string.startswith("kube-probe/"):
        return
    # Deliberately do not trust client trace headers. Server-generated trace
    # IDs are returned only on synthetic lab responses for evidence correlation.
    try:
        g.rsvp_otel_span = tracer.start_span(
            "GET /api/reservations", kind=SpanKind.SERVER,
            attributes={"http.request.method": "GET", "http.route": "/api/reservations"})
        g.rsvp_otel_started = time.monotonic()
    except Exception as error:
        app.logger.warning("telemetry start failed (%s)", type(error).__name__)


@app.after_request
def finish_telemetry(response):
    span = g.pop("rsvp_otel_span", None)
    if span is None:
        return response
    try:
        attributes = {"http.route": "/api/reservations",
                      "http.status_code": str(response.status_code)}
        requests.add(1, attributes)
        duration.record(time.monotonic() - g.rsvp_otel_started, attributes)
        span.set_attribute("http.response.status_code", response.status_code)
        if response.status_code >= 500:
            span.set_status(Status(StatusCode.ERROR))
        response.headers["X-Lab-Trace-ID"] = format(span.get_span_context().trace_id, "032x")
    except Exception as error:
        app.logger.warning("telemetry finish failed (%s)", type(error).__name__)
    finally:
        span.end()
    return response
