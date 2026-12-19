# # argoapp
# # ArgoCD Application for the 3-tier app.
# # Syncs only frontend.yaml and backend.yaml from apps/3tierapp/k8s.

# resource "kubernetes_manifest" "argo_app_3tier" {
#   count = var.is_argo_app ? 1 : 0

#   manifest = {
#     apiVersion = "argoproj.io/v1alpha1"
#     kind       = "Application"
#     metadata = {
#       name       = "${var.environmenmt}-3tierapp"
#       namespace  = "argocd"
#       finalizers = ["resources-finalizer.argocd.argoproj.io"]
#     }
#     spec = {
#       project = "default"

#       source = {
#         repoURL        = "https://github.com/akhileshmishrabiz/july-devops"
#         targetRevision = "argo-${var.environmenmt}"
#         path           = "eks-prod-deploymets/apps/3tierapp/k8s"
#         directory = {
#           include = "{frontend.yaml,backend.yaml}"
#         }
#       }

#       destination = {
#         server    = "https://kubernetes.default.svc"
#         namespace = var.app_namespace
#       }

#       syncPolicy = {
#         automated = {
#           prune    = true
#           selfHeal = true
#         }
#         syncOptions = ["CreateNamespace=true"]
#       }
#     }
#   }

#   depends_on = [kubernetes_namespace.devopsdozo]
# }
