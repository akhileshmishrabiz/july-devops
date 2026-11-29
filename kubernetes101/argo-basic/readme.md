# Argo CD demo

One nginx deployment (public image) deployed through Argo CD on a local kind cluster.
Argo CD is installed with its Helm chart, and an Argo `Application` points at this GitHub repo.

## Layout

```
argo-basic/
├── kind-config.yaml        # kind cluster (maps 8080 -> Argo UI, 8081 -> app)
├── k8s/                    # manifests Argo CD syncs from GitHub
│   ├── namespace.yaml
│   ├── deployment.yaml     # nginx:1.27-alpine, 2 replicas
│   └── service.yaml        # NodePort 30081
├── argocd/
│   ├── values.yaml         # Helm values for argo/argo-cd
│   └── application.yaml    # Argo app -> github.com/akhileshmishrabiz/july-devops, path kubernetes101/argo-basic/k8s
└── scripts/
    ├── setup.sh            # create cluster + install Argo CD + create app
    └── cleanup.sh          # delete cluster
```

## Prereqs
`docker`, `kind`, `kubectl`, `helm`

**Push this folder to GitHub first** — Argo CD pulls `k8s/` from the `main` branch of the remote repo, not your local disk.

## Run

```bash
./scripts/setup.sh
```

- Argo CD UI: http://localhost:8080 (user `admin`, password printed by the script)
- App: http://localhost:8081

Manual steps (what the script does):

```bash
kind create cluster --config kind-config.yaml
helm repo add argo https://argoproj.github.io/argo-helm && helm repo update
helm upgrade --install argocd argo/argo-cd -n argocd --create-namespace -f argocd/values.yaml --wait
kubectl apply -f argocd/application.yaml
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```

## GitOps demo
1. Change `replicas` or the image tag in `k8s/deployment.yaml`, commit and push.
2. Argo CD syncs automatically (polls every ~3 min, or click **Refresh** in the UI).
3. `kubectl delete deploy nginx-demo -n demo-app` — Argo recreates it (selfHeal).

## Cleanup
```bash
./scripts/cleanup.sh
```
