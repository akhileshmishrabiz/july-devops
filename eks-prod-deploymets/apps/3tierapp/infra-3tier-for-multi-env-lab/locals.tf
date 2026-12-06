locals {
  # e.g. "dev-novbatch26" / "prod-novbatch26"
  name_prefix  = "${var.environment}-${var.project}"
  cluster_name = "${var.environment}-${var.project}"

  # prod -> devopsdozo.livingdevops.org, others -> dev-devopsdozo.livingdevops.org
  app_host =var.environment == "prod" ? "${var.app_namespace}.${var.domain_name}" : "${var.environment}-${var.app_namespace}.${var.domain_name}"

  ingress_name   = "${var.environment}-${var.app_namespace}-ingress"
  alb_group_name = "${var.environment}-${var.alb_group_name}"

  common_tags = {
    Environment = var.environment
    Project     = var.project
    ManagedBy   = "Terraform"
  }
}
