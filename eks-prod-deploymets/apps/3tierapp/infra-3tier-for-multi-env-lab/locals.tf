locals {
  # e.g. "dev-novbatch26" / "prod-novbatch26"
  name_prefix  = "${var.environment}-${var.project}"
  cluster_name = "${var.environment}-${var.project}"

  # prod -> devopsdozo.livingdevops.org, others -> dev-devopsdozo.livingdevops.org
  app_host = var.environment == "prod" ? "${var.app_namespace}.${var.domain_name}" : "${var.environment}.${var.app_namespace}.${var.domain_name}"

  ingress_name   = "${var.environment}-${var.app_namespace}-ingress"
  alb_group_name = "${var.environment}-julybatch-k8s"

  # ArgoCD runs on the dev cluster only; every env's app is created there.
  # TODO: move the password to Secrets Manager / TF_VAR instead of keeping it in code
  argocd_server_addr = "argocd.dev.livingdevops.org:443"
  argocd_username    = "admin"
  argocd_password    = "1aq2ctreLHi2xwdg"

  # dev = ArgoCD's own (in-cluster) cluster, any other env must be registered in ArgoCD
  register_cluster_in_argo = var.environment != "dev"

  common_tags = {
    Environment = var.environment
    Project     = var.project
    ManagedBy   = "Terraform"
  }
}
