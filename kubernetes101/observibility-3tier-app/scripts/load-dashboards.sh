#!/usr/bin/env bash
# Ship every JSON in monitoring/dashboards as a ConfigMap; Grafana's sidecar
# picks up ConfigMaps labelled grafana_dashboard=1 and loads them live.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

for f in "$ROOT"/monitoring/dashboards/*.json; do
  name="dashboard-$(basename "$f" .json)"
  kubectl -n monitoring create configmap "$name" --from-file="$(basename "$f")=$f" \
    --dry-run=client -o yaml \
    | kubectl label --local -f - grafana_dashboard=1 -o yaml \
    | kubectl annotate --local -f - grafana_folder="3-Tier App" -o yaml \
    | kubectl apply -f -
done
