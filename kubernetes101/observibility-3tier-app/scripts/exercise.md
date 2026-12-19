# Lab: Observability for a 3-tier app on kind

**Goal:** run the quiz app (React/Express frontend, Flask backend, Postgres) on a
multi-node kind cluster, and add a full observability stack:

- **Prometheus** for metrics.
- **Grafana** for dashboards.
- **Loki + Alloy** for logs.

Then generate load and use the **four golden signals** (traffic, errors, latency,
saturation) to spot and debug problems.

> Run every command from the lab root:
> ```bash
> cd ~/projects/july-devops/kubernetes101/observibility-3tier-app
> ```

---

## Part 0: Prerequisites

| Tool | Check |
|---|---|
| Docker Desktop (give it **≥ 6 GB RAM**, 4+ CPUs) | `docker info` |
| kind | `kind version` |
| kubectl | `kubectl version --client` |
| helm | `helm version` |
| python3 | `python3 --version` |

Ports **80** and **443** on your laptop must be free:
```bash
lsof -nP -iTCP:80 -sTCP:LISTEN; lsof -nP -iTCP:443 -sTCP:LISTEN   # should print nothing
```

> **Shortcut:** `./scripts/setup.sh` does Parts 1–6 in one go. Do the steps by hand the
> first time so you understand each layer, then use the script for later runs.

---

## Part 1: Create the multi-node kind cluster

Read `kind/kind-config.yaml` first. It defines:

- 1 control-plane node, labelled `ingress-ready=true`, with host ports 80/443 mapped to your laptop.
- 2 worker nodes.

```bash
kind create cluster --config kind/kind-config.yaml --wait 120s
kubectl config use-context kind-obs-3tier
kubectl get nodes -o wide
```

✅ **Check:** 3 nodes are `Ready`: `obs-3tier-control-plane`, `obs-3tier-worker`, `obs-3tier-worker2`.

---

## Part 2: Install the monitoring stack

### 2.1 Add the Helm repos
```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana https://grafana.github.io/helm-charts
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update
```

### 2.2 kube-prometheus-stack (Prometheus, Grafana, node-exporter, kube-state-metrics)
Install this **first**: it creates the `ServiceMonitor` CRD that later steps depend on.

```bash
helm upgrade --install kps prometheus-community/kube-prometheus-stack --version 96.8.2 \
  -n monitoring --create-namespace \
  -f monitoring/kube-prometheus-stack-values.yaml --wait --timeout 10m
```

📖 Points to note in `monitoring/kube-prometheus-stack-values.yaml`:

- `serviceMonitorSelectorNilUsesHelmValues: false` makes Prometheus pick up ServiceMonitors from **every** namespace, not only ones labelled for this Helm release.
- The etcd, scheduler, controller-manager and kube-proxy scrapes are disabled. On kind they bind to 127.0.0.1, so they would always show DOWN.
- Loki is pre-registered as a Grafana datasource with `uid: loki`.

### 2.3 ingress-nginx (with metrics and JSON access logs)
```bash
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx --version 4.15.1 \
  -n ingress-nginx --create-namespace \
  -f monitoring/ingress-nginx-values.yaml --wait --timeout 5m
```

📖 How ingress-nginx is set up for kind:

- It runs on the `ingress-ready` control-plane node using `hostPort`, which is how http://localhost reaches it.
- `metrics.serviceMonitor.enabled: true` gives us **edge** golden signals.
- `log-format-upstream` writes JSON access logs, so Loki can parse them with `| json`.

### 2.4 Loki (log storage) and Alloy (log shipper)
```bash
helm upgrade --install loki grafana/loki --version 7.7.0 \
  -n monitoring -f monitoring/loki-values.yaml --wait --timeout 10m

helm upgrade --install alloy grafana/alloy --version 1.17.0 \
  -n monitoring -f monitoring/alloy-values.yaml --wait --timeout 5m
```

📖 Read `monitoring/alloy-values.yaml`. Alloy runs as a **DaemonSet**, one pod per node:

1. It discovers the pods scheduled on its own node.
2. It tails `/var/log/pods/*/<container>/*.log`.
3. It strips the containerd (CRI) prefix from each line.
4. It parses JSON and promotes `level` to a Loki label.
5. It pushes the logs to Loki.

It also tolerates the control-plane taint. Without that, ingress-nginx logs would never be collected.

✅ **Check:**
```bash
kubectl -n monitoring get pods -o wide
```
- `loki-0` is Running.
- There are **3** `alloy-*` pods, one per node.
- Prometheus, Grafana, kube-state-metrics and node-exporter are Running.

---

## Part 3: Build the app images and load them into kind

There is no registry: the images are built locally and copied into every kind node.

```bash
./scripts/build-images.sh
# = docker build -t backend:local app/backend
#   docker build -t frontend:local app/frontend
#   kind load docker-image backend:local frontend:local --name obs-3tier
```

That's why the manifests use `imagePullPolicy: Never`.

✅ **Check:**
```bash
docker exec obs-3tier-worker crictl images | grep -E 'backend|frontend'    # both tagged "local"
```

---

## Part 4: Deploy the database and run migrations

```bash
kubectl apply -f k8s/00-namespace.yaml -f k8s/01-secret.yaml \
              -f k8s/02-configmap.yaml -f k8s/03-postgres.yaml
kubectl -n 3-tier-app rollout status statefulset/postgres --timeout=5m
kubectl get pvc -n 3-tier-app            # bound via kind's "standard" local-path StorageClass
```

Migrations and seeding run **once**, as a Job. If every backend pod ran them at startup instead, two replicas would race each other.

```bash
kubectl apply -f k8s/04-db-migrate-job.yaml
kubectl -n 3-tier-app wait --for=condition=complete job/db-migrate --timeout=5m
kubectl -n 3-tier-app logs job/db-migrate
```

✅ **Check:** the log ends with `Database setup completed successfully!`

> Re-running the Job: `kubectl -n 3-tier-app delete job db-migrate && kubectl apply -f k8s/04-db-migrate-job.yaml`

---

## Part 5: Deploy the backend, frontend, ingress and ServiceMonitors

```bash
kubectl apply -f k8s/05-backend.yaml -f k8s/06-frontend.yaml \
              -f k8s/07-ingress.yaml -f k8s/08-servicemonitors.yaml
kubectl -n 3-tier-app rollout status deploy/backend
kubectl -n 3-tier-app rollout status deploy/frontend
```

Install postgres-exporter for database metrics. It goes in the app namespace so it can read `postgres-secret`.

```bash
helm upgrade --install postgres-exporter prometheus-community/prometheus-postgres-exporter \
  --version 8.4.0 -n 3-tier-app -f monitoring/postgres-exporter-values.yaml --wait
```

✅ **Check:**
```bash
kubectl -n 3-tier-app get pods -o wide        # backend/frontend spread across both workers
curl -s -o /dev/null -w "%{http_code}\n" http://localhost/     # 200
curl -s http://localhost/api/topics | head -c 300; echo
```

Open **http://localhost** in a browser and take one quiz.

---

## Part 6: Load the Golden Signals dashboard

```bash
./scripts/load-dashboards.sh
```

The script turns `monitoring/dashboards/golden-signals.json` into a ConfigMap labelled `grafana_dashboard=1`. Grafana's **sidecar** watches for that label and imports the dashboard automatically; no clicking needed.

| UI | URL | Login |
|---|---|---|
| Grafana | http://grafana.localhost | admin / admin |
| Prometheus | http://prometheus.localhost | – |

If `*.localhost` doesn't resolve on your machine, use port-forwards:
```bash
kubectl -n monitoring port-forward svc/kps-grafana 3000:80                           # http://localhost:3000
kubectl -n monitoring port-forward svc/kps-kube-prometheus-stack-prometheus 9090     # http://localhost:9090
```

✅ **Check:**

- In Grafana: **Dashboards → 3-Tier App → "3-Tier App — Golden Signals"** exists.
- In Prometheus: **Status → Targets**. These are all **UP**:
  - `backend` (2 targets).
  - `frontend` (2 targets).
  - `postgres-exporter-…`
  - `ingress-nginx-controller-metrics`

---

## Part 7: Understand the app instrumentation

Before generating load, look at what the app exposes.

```bash
kubectl -n 3-tier-app port-forward deploy/backend 8000:8000 &
curl -s localhost:8000/metrics | grep -E '^(http_|db_pool|quiz_)' | head -20
kill %1

kubectl -n 3-tier-app port-forward deploy/frontend 8080:80 &
curl -s localhost:8080/metrics | grep -E '^http_|nodejs_eventloop_lag_p99'
kill %1
```

| File | What to look for |
|---|---|
| `app/backend/app/metrics.py` | Counter, Histogram and Gauge definitions. Multiprocess mode (gunicorn has 2 workers). |
| `app/backend/app/__init__.py` | `before_request` / `after_request` / `teardown_request` hooks. The `route` label is the Flask URL rule, which keeps cardinality low. |
| `app/backend/gunicorn.conf.py` | `child_exit` cleans up a dead worker's metric files. |
| `app/frontend/server.js` | prom-client middleware using `res.on('finish')`, a bounded `routeLabel()`, and `/metrics`. |
| `k8s/08-servicemonitors.yaml` | How Prometheus discovers the `/metrics` endpoints. |

**❓ Question:** why does the backend label say `route` and not `endpoint`?
<details><summary>Answer</summary>
prometheus-operator already attaches an <code>endpoint</code> target label (the Service port name). An app label with the same name gets renamed to <code>exported_endpoint</code>.
</details>

---

## Part 8: Generate load and read the golden signals

The load generator uses only the Python standard library, so there is nothing to install. Each virtual user picks from these actions:

- Browse topics.
- Read the wiki.
- Check the leaderboard.
- Take full quizzes (start → submit).
- Hit a few 4xx paths.

```bash
python3 load-test/load_test.py --help
python3 load-test/load_test.py --users 20 --duration 600 --error-rate 0 --slow-rate 0
```

Keep it running and open the dashboard (top right: **Last 15 minutes**, refresh **10s**).

**✍️ Write down your baseline.** You will compare against it in the exercises.

| Signal | Panel | Your value |
|---|---|---|
| Traffic | Traffic (req/s): backend / frontend | |
| Errors | Error rate (5xx %) | |
| Latency | Latency p95 | |
| Saturation | Max CPU % of limit | |

---

## Exercise 1: Errors

Inject 15% server errors:
```bash
python3 load-test/load_test.py --users 20 --duration 300 --error-rate 0.15 --slow-rate 0
```

1. Which panel turns red first? What does **Responses by status code (backend)** show?
2. In **5xx by route**, which route is failing?
3. Scroll to **Error & warning logs** and find the matching log lines.
4. In **Grafana → Explore → Loki**, run:
   ```logql
   {namespace="3-tier-app", app="backend", level="ERROR"} | json
   sum by (route) (count_over_time({namespace="3-tier-app", app="backend"} | json | status >= 500 [1m]))
   {namespace="ingress-nginx"} | json | status >= 500
   ```
5. Compare the **ingress (edge)** error % with the **backend** error %. Are they equal? Why or why not?

---

## Exercise 2: Latency

Inject 20% slow requests (1–3 s each):
```bash
python3 load-test/load_test.py --users 20 --duration 300 --error-rate 0 --slow-rate 0.2
```

1. Compare p50, p95 and p99 in **Latency percentiles by service**. Why does p50 barely move while p99 jumps?
2. Watch **In-flight requests**. Each backend pod has 2 workers × 2 threads = **4** request slots. What happens when in-flight gets close to that?
3. Open **Slow backend requests**, change the *Slow threshold* variable to `2000`, and see the list shrink.
4. Explore → Prometheus:
   ```promql
   histogram_quantile(0.99, sum by (route, le) (rate(http_request_duration_seconds_bucket{job="backend"}[1m])))
   ```

---

## Exercise 3: Saturation

Remove headroom: run 1 backend replica with a tight CPU limit.
```bash
kubectl -n 3-tier-app scale deploy/backend --replicas=1
kubectl -n 3-tier-app set resources deploy/backend -c backend --limits=cpu=200m
kubectl -n 3-tier-app rollout status deploy/backend

python3 load-test/load_test.py --users 40 --duration 300 --spike --error-rate 0 --slow-rate 0
```

1. Watch **CPU usage % of limit** and **CPU throttling**. What do you see?
2. During the spike (middle third of the run), what happens to latency? To errors?
3. Which signal moved **first**: saturation or latency? Why does that order matter for alerting?

Restore the original settings:
```bash
kubectl apply -f k8s/05-backend.yaml
```

---

## Exercise 4: Dependency failure (the database goes away)

Run steady load in one terminal:
```bash
python3 load-test/load_test.py --users 10 --duration 600 --error-rate 0 --slow-rate 0
```

In another terminal, stop Postgres:
```bash
kubectl -n 3-tier-app scale statefulset/postgres --replicas=0
kubectl -n 3-tier-app get pods -w        # watch backend readiness
```

1. What happens to `/health` and to the backend pods' **READY** column? Look at **Ready replicas**.
2. Which status codes does the load test report now? Where do those codes come from: backend, frontend proxy, or ingress?
3. Find the root cause **only from Grafana**:
   ```logql
   {namespace="3-tier-app", app="backend"} |= "health check failed"
   ```
   ```promql
   pg_up
   sum(increase(health_check_failures_total[5m]))
   ```

Bring the database back and watch everything recover:
```bash
kubectl -n 3-tier-app scale statefulset/postgres --replicas=1
```

---

## Exercise 5: Business metrics

The backend also counts quiz submissions: `quiz_submissions_total{topic,result}`.

1. Write a PromQL query for the **quiz pass rate (%)** over the last 5 minutes.
2. Write a PromQL query for **submissions per minute by topic**.
3. Add both as panels to the dashboard. Then click **Save → Save JSON to file**, replace `monitoring/dashboards/golden-signals.json`, and run `./scripts/load-dashboards.sh`.

<details><summary>Answers</summary>

```promql
100 * sum(rate(quiz_submissions_total{result="pass"}[5m])) / sum(rate(quiz_submissions_total[5m]))
sum by (topic) (rate(quiz_submissions_total[5m])) * 60
```
</details>

---

## Exercise 6 (stretch): Alerting rules

Create `k8s/09-alerts.yaml` with a `PrometheusRule` in namespace `3-tier-app` containing:

- **BackendHighErrorRate**: 5xx rate > 5% for 2 minutes.
- **BackendHighLatency**: p95 > 1 s for 5 minutes.
- **PostgresDown**: `pg_up == 0` for 1 minute.

Apply it. Then re-run Exercises 1, 2 and 4 and watch the alerts go **Pending → Firing** on http://prometheus.localhost/alerts.

<details><summary>Starter</summary>

```yaml
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: golden-signals
  namespace: 3-tier-app
spec:
  groups:
    - name: backend
      rules:
        - alert: BackendHighErrorRate
          expr: |
            sum(rate(http_requests_total{job="backend",status=~"5.."}[2m]))
              / sum(rate(http_requests_total{job="backend"}[2m])) > 0.05
          for: 2m
          labels: { severity: warning }
          annotations:
            summary: "Backend 5xx rate is {{ $value | humanizePercentage }}"
```
</details>

---

## Making changes to the app

```bash
# edit app/backend or app/frontend, then:
./scripts/build-images.sh
kubectl -n 3-tier-app rollout restart deploy/backend deploy/frontend
```

---

## Troubleshooting

| Symptom | Look at |
|---|---|
| A pod is stuck | `kubectl get pods -A`, then `kubectl describe pod <pod> -n <ns>` |
| `ErrImageNeverPull` | You skipped `./scripts/build-images.sh` (the images are not in kind) |
| Backend not ready | `kubectl -n 3-tier-app logs job/db-migrate`, `kubectl -n 3-tier-app logs deploy/backend` |
| Target DOWN in Prometheus | `kubectl -n 3-tier-app get svc,endpoints`; the ServiceMonitor port name must match the Service (`http`) |
| No logs in Loki | `kubectl -n monitoring logs ds/alloy`; there should be 3 alloy pods |
| Dashboard missing | `kubectl -n monitoring get cm -l grafana_dashboard=1`, `kubectl -n monitoring logs deploy/kps-grafana -c grafana-sc-dashboard` |
| `localhost` not reachable | Something else is on port 80; check `docker ps` and `lsof -iTCP:80` |

---

## Clean up

```bash
./scripts/teardown.sh        # = kind delete cluster --name obs-3tier
```
