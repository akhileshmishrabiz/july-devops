import json
import sys

PROM = {"type": "prometheus", "uid": "prometheus"}
LOKI = {"type": "loki", "uid": "loki"}
NS = 'namespace="3-tier-app"'
SEL = f'{NS}, job=~"$service"'
RI = "$__rate_interval"

panels = []
_id = [0]
y = [0]


def nid():
    _id[0] += 1
    return _id[0]


def row(title):
    panels.append({"type": "row", "title": title, "id": nid(), "collapsed": False,
                   "gridPos": {"h": 1, "w": 24, "x": 0, "y": y[0]}, "panels": []})
    y[0] += 1


def ts(title, targets, x, w, h=8, unit="short", desc="", stack=False, thresholds=None, ds=PROM, legend_calcs=None):
    p = {
        "type": "timeseries", "title": title, "id": nid(), "datasource": ds, "description": desc,
        "gridPos": {"h": h, "w": w, "x": x, "y": y[0]},
        "fieldConfig": {"defaults": {"unit": unit, "custom": {"lineWidth": 2, "fillOpacity": 10,
                                                               "showPoints": "never",
                                                               "stacking": {"mode": "normal" if stack else "none"}}},
                        "overrides": []},
        "options": {"legend": {"displayMode": "table", "placement": "bottom",
                               "calcs": legend_calcs or ["mean", "max", "lastNotNull"]},
                    "tooltip": {"mode": "multi", "sort": "desc"}},
        "targets": [{"refId": chr(65 + i), "datasource": ds, "expr": e, "legendFormat": l}
                    for i, (e, l) in enumerate(targets)],
    }
    if thresholds:
        p["fieldConfig"]["defaults"]["thresholds"] = {"mode": "absolute", "steps": thresholds}
        p["fieldConfig"]["defaults"]["custom"]["thresholdsStyle"] = {"mode": "line+area"}
    panels.append(p)


def stat(title, expr, x, w, unit, steps, desc=""):
    panels.append({
        "type": "stat", "title": title, "id": nid(), "datasource": PROM, "description": desc,
        "gridPos": {"h": 4, "w": w, "x": x, "y": y[0]},
        "fieldConfig": {"defaults": {"unit": unit, "decimals": 2, "color": {"mode": "thresholds"},
                                     "thresholds": {"mode": "absolute", "steps": steps}}, "overrides": []},
        "options": {"reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
                    "colorMode": "background", "graphMode": "area", "textMode": "value_and_name"},
        "targets": [{"refId": "A", "datasource": PROM, "expr": expr, "legendFormat": "{{job}}"}],
    })


def logs(title, expr, x, w, h=10, desc=""):
    panels.append({
        "type": "logs", "title": title, "id": nid(), "datasource": LOKI, "description": desc,
        "gridPos": {"h": h, "w": w, "x": x, "y": y[0]},
        "options": {"showTime": True, "wrapLogMessage": True, "prettifyLogMessage": False,
                    "enableLogDetails": True, "sortOrder": "Descending", "dedupStrategy": "none"},
        "targets": [{"refId": "A", "datasource": LOKI, "expr": expr, "queryType": "range"}],
    })


GREEN, YELLOW, RED = "green", "#EAB839", "red"

# ---------------------------------------------------------------- overview
row("Overview — the four golden signals (backend + frontend)")
stat("Traffic (req/s)", f'sum by (job) (rate(http_requests_total{{{SEL}}}[{RI}]))', 0, 6, "reqps",
     [{"color": "blue", "value": None}])
stat("Error rate (5xx %)",
     f'100 * sum by (job) (rate(http_requests_total{{{SEL}, status=~"5.."}}[{RI}])) '
     f'/ clamp_min(sum by (job) (rate(http_requests_total{{{SEL}}}[{RI}])), 1e-9)', 6, 6, "percent",
     [{"color": GREEN, "value": None}, {"color": YELLOW, "value": 1}, {"color": RED, "value": 5}])
stat("Latency p95",
     f'histogram_quantile(0.95, sum by (job, le) (rate(http_request_duration_seconds_bucket{{{SEL}}}[{RI}])))',
     12, 6, "s", [{"color": GREEN, "value": None}, {"color": YELLOW, "value": 0.3}, {"color": RED, "value": 1}])
stat("Saturation (max CPU % of limit)",
     f'max by (job) (label_replace(sum by (pod) (rate(container_cpu_usage_seconds_total{{{NS}, container!="", container!="POD"}}[{RI}])) '
     f'/ sum by (pod) (kube_pod_container_resource_limits{{{NS}, resource="cpu"}}), "job", "$1", "pod", "(backend|frontend|postgres).*")) * 100',
     18, 6, "percent", [{"color": GREEN, "value": None}, {"color": YELLOW, "value": 70}, {"color": RED, "value": 90}])
y[0] += 4

# ---------------------------------------------------------------- traffic
row("Traffic")
ts("Requests per second by service",
   [(f'sum by (job) (rate(http_requests_total{{{SEL}}}[{RI}]))', "{{job}}"),
    (f'sum(rate(nginx_ingress_controller_requests{{ingress="app"}}[{RI}]))', "ingress (edge)")],
   0, 12, unit="reqps", desc="Ingress = everything users send; frontend = proxied + static; backend = API only.")
ts("Backend requests per second by route",
   [(f'sum by (route) (rate(http_requests_total{{{NS}, job="backend"}}[{RI}]))', "{{route}}")],
   12, 12, unit="reqps", stack=True)
y[0] += 8

# ---------------------------------------------------------------- errors
row("Errors")
ts("Error rate % (5xx) by service",
   [(f'100 * sum by (job) (rate(http_requests_total{{{SEL}, status=~"5.."}}[{RI}])) '
     f'/ clamp_min(sum by (job) (rate(http_requests_total{{{SEL}}}[{RI}])), 1e-9)', "{{job}}"),
    (f'100 * sum(rate(nginx_ingress_controller_requests{{ingress="app", status=~"5.."}}[{RI}])) '
     f'/ clamp_min(sum(rate(nginx_ingress_controller_requests{{ingress="app"}}[{RI}])), 1e-9)', "ingress (edge)")],
   0, 12, unit="percent", thresholds=[{"color": "transparent", "value": None}, {"color": RED, "value": 5}])
ts("Responses by status code (backend)",
   [(f'sum by (status) (rate(http_requests_total{{{NS}, job="backend"}}[{RI}]))', "{{status}}")],
   12, 12, unit="reqps", stack=True)
y[0] += 8
ts("5xx by route (backend)",
   [(f'sum by (route, status) (rate(http_requests_total{{{NS}, job="backend", status=~"5.."}}[{RI}]))',
     "{{status}} {{route}}")], 0, 12, unit="reqps")
ts("4xx by route (backend)",
   [(f'sum by (route, status) (rate(http_requests_total{{{NS}, job="backend", status=~"4.."}}[{RI}]))',
     "{{status}} {{route}}")], 12, 12, unit="reqps")
y[0] += 8

# ---------------------------------------------------------------- latency
row("Latency")
q = lambda p, by: (f'histogram_quantile({p}, sum by ({by}le) (rate(http_request_duration_seconds_bucket{{{SEL}}}[{RI}])))')
ts("Latency percentiles by service",
   [(q(0.50, "job, "), "p50 {{job}}"), (q(0.95, "job, "), "p95 {{job}}"), (q(0.99, "job, "), "p99 {{job}}")],
   0, 12, unit="s", thresholds=[{"color": "transparent", "value": None}, {"color": RED, "value": 1}])
ts("Backend p95 latency by route",
   [(f'histogram_quantile(0.95, sum by (route, le) (rate(http_request_duration_seconds_bucket{{{NS}, job="backend"}}[{RI}])))',
     "{{route}}")], 12, 12, unit="s")
y[0] += 8
ts("Edge latency (ingress-nginx)",
   [(f'histogram_quantile({p}, sum by (le) (rate(nginx_ingress_controller_request_duration_seconds_bucket{{ingress="app"}}[{RI}])))',
     f"p{int(p * 100)}") for p in (0.5, 0.95, 0.99)], 0, 12, unit="s")
ts("Average latency by service",
   [(f'sum by (job) (rate(http_request_duration_seconds_sum{{{SEL}}}[{RI}])) '
     f'/ clamp_min(sum by (job) (rate(http_request_duration_seconds_count{{{SEL}}}[{RI}])), 1e-9)', "{{job}}")],
   12, 12, unit="s")
y[0] += 8

# ---------------------------------------------------------------- saturation
row("Saturation")
ts("CPU usage % of limit (per pod)",
   [(f'100 * sum by (pod) (rate(container_cpu_usage_seconds_total{{{NS}, container!="", container!="POD"}}[{RI}])) '
     f'/ sum by (pod) (kube_pod_container_resource_limits{{{NS}, resource="cpu"}})', "{{pod}}")],
   0, 8, unit="percent", thresholds=[{"color": "transparent", "value": None}, {"color": RED, "value": 90}])
ts("Memory working set % of limit (per pod)",
   [(f'100 * sum by (pod) (container_memory_working_set_bytes{{{NS}, container!="", container!="POD"}}) '
     f'/ sum by (pod) (kube_pod_container_resource_limits{{{NS}, resource="memory"}})', "{{pod}}")],
   8, 8, unit="percent", thresholds=[{"color": "transparent", "value": None}, {"color": RED, "value": 90}])
ts("CPU throttling (% of periods throttled)",
   [(f'100 * sum by (pod) (rate(container_cpu_cfs_throttled_periods_total{{{NS}, container!=""}}[{RI}])) '
     f'/ clamp_min(sum by (pod) (rate(container_cpu_cfs_periods_total{{{NS}, container!=""}}[{RI}])), 1e-9)', "{{pod}}")],
   16, 8, unit="percent", desc="High throttling = the pod wants more CPU than its limit allows.")
y[0] += 8
ts("In-flight requests",
   [(f'sum by (job) (http_requests_in_progress{{{SEL}}})', "{{job}}")], 0, 6, unit="short",
   desc="Backend capacity = 2 workers x 2 threads = 4 per pod. Sustained values near that = queueing.")
ts("DB pool connections in use (backend)",
   [(f'sum by (pod) (db_pool_connections_in_use{{{NS}, job="backend"}})', "{{pod}}")], 6, 6)
ts("Postgres connections by state",
   [(f'sum by (state) (pg_stat_activity_count{{datname="devops_learning"}})', "{{state}}"),
    ('max(pg_settings_max_connections)', "max_connections")], 12, 6)
ts("Frontend event-loop lag p99",
   [(f'max by (pod) (nodejs_eventloop_lag_p99_seconds{{{NS}, job="frontend"}})', "{{pod}}")], 18, 6, unit="s")
y[0] += 8
ts("Postgres transactions / s",
   [(f'sum(rate(pg_stat_database_xact_commit{{datname="devops_learning"}}[{RI}]))', "commits"),
    (f'sum(rate(pg_stat_database_xact_rollback{{datname="devops_learning"}}[{RI}]))', "rollbacks")], 0, 8)
ts("Pod restarts (last 1h)",
   [(f'sum by (pod) (increase(kube_pod_container_status_restarts_total{{{NS}}}[1h]))', "{{pod}}")], 8, 8)
ts("Ready replicas",
   [(f'kube_deployment_status_replicas_available{{{NS}}}', "{{deployment}} available"),
    (f'kube_deployment_spec_replicas{{{NS}}}', "{{deployment}} desired")], 16, 8)
y[0] += 8

# ---------------------------------------------------------------- logs
row("Logs (Loki)")
ts("Log volume by level",
   [(f'sum by (level) (count_over_time({{{NS}, app=~"$service"}} [$__auto]))', "{{level}}")],
   0, 12, unit="short", stack=True, ds=LOKI, legend_calcs=["sum"])
ts("Errors in logs by app",
   [(f'sum by (app) (count_over_time({{{NS}, level="ERROR"}} [$__auto]))', "{{app}}")],
   12, 12, unit="short", stack=True, ds=LOKI, legend_calcs=["sum"])
y[0] += 8
logs("Error & warning logs", f'{{{NS}, app=~"$service", level=~"ERROR|WARNING"}} | json | line_format "{{{{.level}}}} {{{{.method}}}} {{{{.path}}}} {{{{.status}}}} {{{{.duration_ms}}}}ms {{{{.message}}}}"', 0, 12)
logs("Slow backend requests (> $slow_ms ms)", f'{{{NS}, app="backend"}} | json | duration_ms > $slow_ms', 12, 12,
     desc="Derived purely from structured logs — useful to correlate a latency spike with the exact requests.")
y[0] += 10
logs("Ingress 5xx access logs", '{namespace="ingress-nginx"} | json | status >= 500', 0, 12, h=8)
logs("All app logs ($service)", f'{{{NS}, app=~"$service"}}', 12, 12, h=8)
y[0] += 8

dashboard = {
    "uid": "golden-signals-3tier",
    "title": "3-Tier App — Golden Signals",
    "tags": ["golden-signals", "3-tier-app"],
    "timezone": "browser",
    "schemaVersion": 39,
    "version": 1,
    "editable": True,
    "refresh": "10s",
    "time": {"from": "now-30m", "to": "now"},
    "templating": {"list": [
        {"name": "service", "label": "Service", "type": "custom", "query": "backend,frontend",
         "multi": True, "includeAll": True,
         "current": {"selected": True, "text": ["All"], "value": ["$__all"]},
         "options": []},
        {"name": "slow_ms", "label": "Slow threshold (ms)", "type": "textbox", "query": "500",
         "current": {"text": "500", "value": "500"}},
    ]},
    "annotations": {"list": []},
    "links": [{"title": "Explore logs", "type": "link", "url": "/explore", "icon": "doc"}],
    "panels": panels,
}
json.dump(dashboard, open(sys.argv[1], "w"), indent=2)
print(len(panels), "panels")
