#!/usr/bin/env bash
# Creates a kind cluster, installs Argo CD via Helm, and creates the demo Argo app.
set -euo pipefail

CLUSTER_NAME="argo-demo"
ARGO_NS="argocd"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

for bin in kind kubectl helm; do
  command -v "$bin" >/dev/null || { echo "ERROR: $bin not installed"; exit 1; }
done

echo "==> [1/4] Creating kind cluster '${CLUSTER_NAME}'"
if kind get clusters | grep -qx "${CLUSTER_NAME}"; then
  echo "    cluster already exists, skipping"
else
  kind create cluster --config "${ROOT_DIR}/kind-config.yaml"
fi
kubectl config use-context "kind-${CLUSTER_NAME}"

echo "==> [2/4] Installing Argo CD (Helm chart argo/argo-cd)"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo
helm upgrade --install argocd argo/argo-cd \
  --namespace "${ARGO_NS}" --create-namespace \
  -f "${ROOT_DIR}/argocd/values.yaml" \
  --wait --timeout 10m

echo "==> [3/4] Creating Argo CD Application"
kubectl apply -f "${ROOT_DIR}/argocd/application.yaml"

echo "==> [4/4] Done"
PASSWORD=$(kubectl -n "${ARGO_NS}" get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d)
cat <<INFO

Argo CD UI : http://localhost:8080
Username   : admin
Password   : ${PASSWORD}

Demo app   : http://localhost:8081   (after Argo syncs, ~1 min)

Check status:
  kubectl get applications -n ${ARGO_NS}
  kubectl get pods -n demo-app
INFO
