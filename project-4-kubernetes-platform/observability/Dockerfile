ARG LAB_BASE
FROM ${LAB_BASE}
USER root
COPY observability-python.lock /tmp/observability-python.lock
RUN pip install --no-cache-dir --only-binary=:all: --require-hashes --no-deps -r /tmp/observability-python.lock \
    && pip check && rm /tmp/observability-python.lock
COPY telemetry.py /app/telemetry.py
USER app
