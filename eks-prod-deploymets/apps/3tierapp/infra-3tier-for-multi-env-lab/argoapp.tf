# ArgoCD Application for the 3-tier app, one per environment.
#
# ArgoCD runs only on the dev cluster (https://argocd.dev.livingdevops.org).
# Both envs talk to that ArgoCD through the argocd provider (provider.tf):
#   - dev  run -> app deploys to the in-cluster destination (dev cluster)
#   - prod run -> registers the prod EKS cluster in ArgoCD, then the app deploys there
#
# Syncs only frontend.yaml and backend.yaml from apps/3tierapp/k8s on branch argo-<env>
# (the deploy workflows bump the image tags on that branch).

# ---------------------------------------------------------------------------
# Register the prod cluster with ArgoCD (prod run only)
# The kubernetes provider here points at the prod cluster, so this creates an
# "argocd-manager" service account there and hands its token to ArgoCD.
# ---------------------------------------------------------------------------

resource "kubernetes_service_account_v1" "argocd_manager" {
  count = local.register_cluster_in_argo ? 1 : 0

  metadata {
    name      = "argocd-manager"
    namespace = "kube-system"
  }
}

resource "kubernetes_cluster_role_binding_v1" "argocd_manager" {
  count = local.register_cluster_in_argo ? 1 : 0

  metadata {
    name = "argocd-manager-role-binding"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "cluster-admin"
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.argocd_manager[0].metadata[0].name
    namespace = kubernetes_service_account_v1.argocd_manager[0].metadata[0].namespace
  }
}

# long-lived token for the service account (k8s >= 1.24 no longer auto-creates one)
resource "kubernetes_secret_v1" "argocd_manager_token" {
  count = local.register_cluster_in_argo ? 1 : 0

  metadata {
    name      = "argocd-manager-token"
    namespace = "kube-system"
    annotations = {
      "kubernetes.io/service-account.name" = kubernetes_service_account_v1.argocd_manager[0].metadata[0].name
    }
  }

  type                           = "kubernetes.io/service-account-token"
  wait_for_service_account_token = true
}

resource "argocd_cluster" "this" {
  count = local.register_cluster_in_argo ? 1 : 0

  name   = local.cluster_name # prod-novbatch26
  server = data.aws_eks_cluster.cluster.endpoint

  config {
    bearer_token = kubernetes_secret_v1.argocd_manager_token[0].data["token"]

    tls_client_config {
      ca_data = base64decode(data.aws_eks_cluster.cluster.certificate_authority[0].data)
    }
  }

  depends_on = [kubernetes_cluster_role_binding_v1.argocd_manager]
}

# ---------------------------------------------------------------------------
# ArgoCD Application (dev-3tierapp / prod-3tierapp)
# ---------------------------------------------------------------------------

resource "argocd_application" "app_3tier" {
  count = var.is_argo_app ? 1 : 0

  metadata {
    name      = "${var.environment}-3tierapp"
    namespace = "argocd"
  }

  # delete the k8s resources when the Application is destroyed
  cascade = true

  spec {
    project = "default"

    source {
      repo_url        = "https://github.com/akhileshmishrabiz/july-devops"
      target_revision = "argo-${var.environment}"
      path            = "eks-prod-deploymets/apps/3tierapp/k8s"

      directory {
        include = "{frontend.yaml,backend.yaml}"
      }
    }

    destination {
      server    = local.register_cluster_in_argo ? argocd_cluster.this[0].server : "https://kubernetes.default.svc"
      namespace = var.app_namespace
    }

    sync_policy {
      automated {
        prune     = true
        self_heal = true
      }
      sync_options = ["CreateNamespace=true"]
    }
  }

  # namespace, secrets and configmaps the app needs are created by this stack
  depends_on = [
    kubernetes_namespace.devopsdozo,
    kubernetes_secret.backend_secret,
    kubernetes_config_map.backend_config,
    kubernetes_config_map.frontend_config,
  ]
}
