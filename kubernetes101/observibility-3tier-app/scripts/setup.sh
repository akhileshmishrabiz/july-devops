#!/usr/bin/env bash
# One-shot setup: kind cluster -> ingress -> monitoring (Prometheus/Grafana/Loki/Alloy)
# -> app images -> postgres -> migrations -> backend/frontend -> dashboards.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLUSTER="obs-3tier"
APP_NS="3-tier-app"
MON_NS="monitoring"

# Chart versions pinned so the lab is reproducible.
KPS_VERSION="96.8.2"
LOKI_VERSION="7.7.0"
ALLOY_VERSION="1.17.0"
PGEXP_VERSION="8.4.0"
INGRESS_VERSION="4.15.1"

step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }

for bin in kind kubectl helm docker; do
  command -v "$bin" >/dev/null || { echo "missing: $bin"; exit 1; }
done

step "1/8 kind cluster ($CLUSTER: 1 control-plane + 2 workers)"
if ! kind get clusters | grep -qx "$CLUSTER"; then
  kind create cluster --config "$ROOT/kind/kind-config.yaml" --wait 120s
fi
kubectl config use-context "kind-$CLUSTER" >/dev/null
kubectl get nodes -o wide

step "2/8 helm repos"
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo add grafana https://grafana.github.io/helm-charts >/dev/null 2>&1 || true
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx >/dev/null 2>&1 || true
helm repo update >/dev/null

step "3/8 kube-prometheus-stack (Prometheus, Grafana, node-exporter, kube-state-metrics)"
# Installed first so the ServiceMonitor CRD exists for everything after it.
helm upgrade --install kps prometheus-community/kube-prometheus-stack --version "$KPS_VERSION" \
  -n "$MON_NS" --create-namespace -f "$ROOT/monitoring/kube-prometheus-stack-values.yaml" --wait --timeout 10m

step "4/8 ingress-nginx"
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx --version "$INGRESS_VERSION" \
  -n ingress-nginx --create-namespace -f "$ROOT/monitoring/ingress-nginx-values.yaml" --wait --timeout 5m

step "5/8 Loki + Alloy (logs)"
helm upgrade --install loki grafana/loki --version "$LOKI_VERSION" \
  -n "$MON_NS" -f "$ROOT/monitoring/loki-values.yaml" --wait --timeout 10m
helm upgrade --install alloy grafana/alloy --version "$ALLOY_VERSION" \
  -n "$MON_NS" -f "$ROOT/monitoring/alloy-values.yaml" --wait --timeout 5m

step "6/8 build app images and load them into kind"
"$ROOT/scripts/build-images.sh"

step "7/8 app: postgres -> migrations -> backend/frontend"
kubectl apply -f "$ROOT/k8s/00-namespace.yaml" -f "$ROOT/k8s/01-secret.yaml" \
  -f "$ROOT/k8s/02-configmap.yaml" -f "$ROOT/k8s/03-postgres.yaml"
kubectl -n "$APP_NS" rollout status statefulset/postgres --timeout=5m

kubectl -n "$APP_NS" delete job db-migrate --ignore-not-found
kubectl apply -f "$ROOT/k8s/04-db-migrate-job.yaml"
kubectl -n "$APP_NS" wait --for=condition=complete job/db-migrate --timeout=5m

kubectl apply -f "$ROOT/k8s/05-backend.yaml" -f "$ROOT/k8s/06-frontend.yaml" \
  -f "$ROOT/k8s/07-ingress.yaml" -f "$ROOT/k8s/08-servicemonitors.yaml"
kubectl -n "$APP_NS" rollout status deploy/backend --timeout=5m
kubectl -n "$APP_NS" rollout status deploy/frontend --timeout=5m

helm upgrade --install postgres-exporter prometheus-community/prometheus-postgres-exporter \
  --version "$PGEXP_VERSION" -n "$APP_NS" -f "$ROOT/monitoring/postgres-exporter-values.yaml" --wait

step "8/8 Grafana dashboards"
"$ROOT/scripts/load-dashboards.sh"

cat <<MSG

All set.
  App         http://localhost
  Grafana     http://grafana.localhost      (admin / admin) -> Dashboards -> "3-Tier App — Golden Signals"
  Prometheus  http://prometheus.localhost   (Status -> Targets)

Generate load:
  python3 $ROOT/load-test/load_test.py --users 30 --duration 600

If *.localhost doesn't resolve on your machine, use port-forwards instead:
  kubectl -n $MON_NS port-forward svc/kps-grafana 3000:80
  kubectl -n $MON_NS port-forward svc/kps-kube-prometheus-stack-prometheus 9090
MSG
