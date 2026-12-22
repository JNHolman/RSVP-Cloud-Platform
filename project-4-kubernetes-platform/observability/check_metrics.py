"""Check Prometheus and the provisioned Grafana dashboard through loopback."""
import json
import math
import pathlib
import sys
import time
import urllib.parse
import urllib.request

PROM = "http://127.0.0.1:19090"
GRAF = "http://127.0.0.1:13000"
PROXY = GRAF + "/api/datasources/proxy/uid/rsvp-prom"
QUERIES = {
    "Reservation requests / second": 'sum(rate(rsvp_http_requests_total[30s]))',
    "Reservation server errors / second": 'sum(rate(rsvp_http_requests_total{http_status_code=~"5.."}[30s])) or vector(0)',
    "Reservation p95 latency": 'histogram_quantile(0.95, sum by (le) (rate(rsvp_http_request_duration_seconds_bucket[30s])))',
}


def get(base, path, params=None):
    url = base + path + ("?" + urllib.parse.urlencode(params) if params else "")
    with urllib.request.urlopen(url, timeout=5) as response:
        return json.load(response)


def query(base, expr, when):
    obj = get(base, "/api/v1/query", {"query": expr, "time": when})
    assert obj["status"] == "success" and obj["data"]["resultType"] == "vector", obj
    return obj["data"]["result"]


def number(vector):
    assert len(vector) == 1, vector
    value = float(vector[0]["value"][1])
    assert math.isfinite(value), vector
    return value


def healthy_targets():
    obj = get(PROM, "/api/v1/targets")
    targets = [{"job": r["labels"]["job"], "health": r["health"],
                "scrape_url": r["scrapeUrl"], "last_scrape": r["lastScrape"]}
               for r in obj["data"]["activeTargets"]]
    assert sorted((r["job"], r["health"]) for r in targets) == [
        ("prometheus", "up"), ("rsvp-collector", "up")], targets
    return targets


def alert_state():
    obj = get(PROM, "/api/v1/rules", {"type": "alert"})
    rules = [r for group in obj["data"]["groups"] for r in group["rules"]
             if r["name"] == "ReservationErrors"]
    assert len(rules) == 1 and rules[0]["health"] == "ok", rules
    r = rules[0]
    return {"name": r["name"], "state": r["state"], "query": r["query"],
            "alerts": [{"state": a["state"], "activeAt": a["activeAt"],
                        "value": a["value"]} for a in r["alerts"]]}


def dashboard(mode):
    obj = get(GRAF, "/api/dashboards/uid/rsvp-sli")["dashboard"]
    panels = {p["title"]: p["targets"][0]["expr"] for p in obj["panels"]}
    assert panels == QUERIES and len(obj["panels"]) == 3, panels
    assert all(p["datasource"]["uid"] == "rsvp-prom" and len(p["targets"]) == 1
               for p in obj["panels"])
    datasource = get(GRAF, "/api/datasources/uid/rsvp-prom")
    assert datasource["type"] == "prometheus" and datasource["url"] == "http://prometheus:9090"
    when = int(time.time()) - 1
    values = {}
    for title, expr in panels.items():
        direct = query(PROM, expr, when)
        through_grafana = query(PROXY, expr, when)
        assert direct == through_grafana, (title, direct, through_grafana)
        values[title] = {"query": expr, "prometheus": direct, "grafana": through_grafana}
    rate, error, latency = (number(v["prometheus"]) for v in values.values())
    assert rate > 0 and 0 < latency <= 5, (rate, error, latency)
    assert error > 0 if mode == "firing" else error == 0, error
    instances = query(PROM, 'sum by (service_instance_id) (rsvp_http_requests_total{http_status_code="200"})', when)
    assert len(instances) == 2 and all(float(r["value"][1]) > 0 for r in instances), instances
    return {"timestamp": when, "dashboard_uid": obj["uid"], "datasource_uid": datasource["uid"],
            "targets": healthy_targets(), "alert": alert_state(), "queries": values,
            "instances": instances}


def retry(fn, seconds=90):
    deadline = time.monotonic() + seconds
    while True:
        try:
            return fn()
        except (AssertionError, KeyError, ValueError, OSError) as error:
            if time.monotonic() >= deadline:
                raise
            time.sleep(2)


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode == "targets":
        result = retry(healthy_targets)
    elif mode in ("baseline", "firing"):
        def check():
            result = dashboard(mode)
            assert result["alert"]["state"] == ("firing" if mode == "firing" else "inactive"), result["alert"]
            return result
        result = retry(check, 35)
    elif mode == "cleared":
        def check():
            result = alert_state()
            assert result["state"] == "inactive" and result["alerts"] == [], result
            return result
        result = retry(check, 90)
    else:
        raise SystemExit("invalid metrics mode")
    print(json.dumps(result, indent=2))
