# Observability for the 3-tier app on kind

The day6 quiz app (React/Express frontend, Flask backend, Postgres), running on a
local multi-node **kind** cluster with:

- **Prometheus**: metrics, via kube-prometheus-stack.
- **Grafana**: dashboards, including a **Golden Signals** dashboard.
- **Loki**: logs, shipped by **Grafana Alloy**.
- **postgres-exporter**: DB metrics.
- **ingress-nginx metrics**: edge traffic, errors and latency.
- **Load-test script** to make all of it move.

```
                laptop :80/:443
                      │
        ┌─────────────▼──────────────┐   kind cluster "obs-3tier"
        │ control-plane (ingress-ready)│   ├─ worker 1
        │   ingress-nginx  (hostPort) │   └─ worker 2
        └─────────────┬──────────────┘
   localhost          │ grafana.localhost / prometheus.localhost
        ▼             ▼
   frontend (x2) ──/api──▶ backend (x2, gunicorn) ──▶ postgres (StatefulSet, PVC)
      /metrics               /metrics                    ▲
         ▲                      ▲                        │ postgres-exporter
         └──── ServiceMonitors ─┴──── Prometheus ◀───────┘
   container stdout ─▶ /var/log/pods ─▶ Alloy (DaemonSet) ─▶ Loki ─▶ Grafana
```

## Prerequisites

You need Docker (give it at least 6 GB RAM), `kind`, `kubectl`, `helm` and `python3`.

## Quick start

```bash
./scripts/setup.sh                               # ~10 min the first time (image builds)
python3 load-test/load_test.py --users 30 --duration 600
```

| What        | URL                               | Login         |
|-------------|-----------------------------------|---------------|
| App         | http://localhost                  |               |
| Grafana     | http://grafana.localhost          | admin / admin |
| Prometheus  | http://prometheus.localhost       |               |

In Grafana, open **Dashboards → 3-Tier App → 3-Tier App — Golden Signals**.

If `*.localhost` doesn't resolve for you, port-forward instead:
`kubectl -n monitoring port-forward svc/kps-grafana 3000:80`

Tear everything down with `./scripts/teardown.sh`.

## Layout

```
app/                     copy of day6/app, instrumented (see "What changed in the app")
kind/kind-config.yaml    1 control-plane + 2 workers, host ports 80/443
k8s/                     namespace, secrets, configmap, postgres, migrate Job,
                         backend, frontend, ingress, ServiceMonitors
monitoring/              Helm values: kube-prometheus-stack, loki, alloy,
                         ingress-nginx, postgres-exporter
monitoring/dashboards/   golden-signals.json (loaded via Grafana sidecar ConfigMap)
                         generate_dashboard.py → regenerates the JSON
scripts/                 setup.sh, build-images.sh, load-dashboards.sh, teardown.sh
load-test/load_test.py   stdlib-only load generator
```

## What changed in the app

The original code emitted **CloudWatch EMF** lines only, with no Prometheus endpoint, so this copy adds the following.

**Backend (Flask/gunicorn)**

- `app/metrics.py` uses `prometheus_client` in **multiprocess mode**, because gunicorn runs two workers. `gunicorn.conf.py` cleans up the metric files of dead workers. It exposes:
  - `http_requests_total{method,route,status}` for traffic and errors.
  - `http_request_duration_seconds` (histogram) for latency.
  - `http_requests_in_progress` and `db_pool_connections_in_use` for saturation.
  - `quiz_submissions_total{topic,result}` and `health_check_failures_total` for the business and health side.
- `route` is the Flask route template (not `endpoint`, which prometheus-operator already uses as a target label), for example `/api/wiki/<string:slug>`, so label cardinality stays bounded.
- `GET /metrics` is new.
- JSON logs now use `level`, `time` and `logger` keys. 4xx responses log as `WARNING` and 5xx as `ERROR`, so Loki can filter by level.
- `/api/chaos/error` and `/api/chaos/slow` are demo-only endpoints, enabled by `CHAOS_ENABLED=true`. The load test uses them to inject 5xx errors and latency.
- `Werkzeug` is pinned to 2.2.3 to match Flask 2.2.

**Frontend (Express)**

- `prom-client` provides the same `http_requests_total` / `http_request_duration_seconds` metrics. The `route` label is `/api/*`, `/static/*` or `spa`. Default Node.js metrics such as event-loop lag, heap and CPU are included.
- `proxy_errors_total` is a new counter, and backend-unreachable now returns 502.
- Logs are one JSON line per request (previously several unstructured `console.log` lines).

**Kubernetes**

- Migrations and seeding run once in a `db-migrate` Job. Previously every backend pod ran `migrate.sh`, so two replicas would race.
- Images are built locally and `kind load`ed (`imagePullPolicy: Never`), so no ECR is needed.

## Golden signals: where each one comes from

| Signal     | Metric(s) | Panel(s) |
|------------|-----------|----------|
| Traffic    | `http_requests_total`, `nginx_ingress_controller_requests` | RPS by service / route |
| Errors     | `http_requests_total{status=~"5.."}`, ingress 5xx, `level="ERROR"` logs | Error %, status codes, 5xx/4xx by route, error logs |
| Latency    | `http_request_duration_seconds_bucket`, `nginx_ingress_controller_request_duration_seconds_bucket` | p50/p95/p99 by service, p95 by route, edge latency, slow-request logs |
| Saturation | cAdvisor CPU/memory vs `kube_pod_container_resource_limits`, CPU throttling, in-flight requests, DB pool, `pg_stat_activity_count`, Node event-loop lag | Saturation row |

## Load testing

```bash
python3 load-test/load_test.py                            # 20 users, 5 min, 2% errors, 2% slow
python3 load-test/load_test.py --users 50 --ramp 60       # bigger, ramped
python3 load-test/load_test.py --error-rate 0.15          # watch the error panels light up
python3 load-test/load_test.py --slow-rate 0.2            # watch p95/p99 + in-flight climb
python3 load-test/load_test.py --spike --duration 600     # 3x users in the middle third
python3 load-test/load_test.py --error-rate 0 --slow-rate 0  # clean traffic only
```

The simulated users do the following:

- Browse the home page and topics.
- Read wiki pages.
- Check the leaderboard.
- Take full quizzes (start, answer, submit, view history).
- Hit some realistic 4xx paths: unknown wiki page, invalid player name, empty submit.

## Handy queries

PromQL:

```promql
# backend RPS by route
sum by (route) (rate(http_requests_total{namespace="3-tier-app",job="backend"}[1m]))
# p95 latency per service
histogram_quantile(0.95, sum by (job, le) (rate(http_request_duration_seconds_bucket{namespace="3-tier-app"}[5m])))
# quiz pass rate
sum(rate(quiz_submissions_total{result="pass"}[5m])) / sum(rate(quiz_submissions_total[5m]))
```

LogQL (Grafana → Explore → Loki):

```logql
{namespace="3-tier-app", app="backend", level="ERROR"} | json
{namespace="3-tier-app", app="backend"} | json | duration_ms > 1000
sum by (route) (count_over_time({namespace="3-tier-app", app="backend"} | json | status >= 500 [5m]))
{namespace="ingress-nginx"} | json | status >= 500
```

## Troubleshooting

```bash
kubectl get pods -A
kubectl -n 3-tier-app logs job/db-migrate
kubectl -n monitoring logs ds/alloy           # log shipping
open http://prometheus.localhost/targets      # backend/frontend/postgres/ingress should be UP
```

After changing app code, run `./scripts/build-images.sh && kubectl -n 3-tier-app rollout restart deploy/backend deploy/frontend`.

Note: everything here is a lab setup. Credentials are in plain Secrets, chaos endpoints are on, `/metrics` on the frontend is reachable through the ingress, and Loki uses local filesystem storage.
