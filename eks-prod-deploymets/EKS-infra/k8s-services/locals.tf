locals {
  eks_cluster_name = "${var.environmenmt}-${var.eks_cluster_name}"
  monitoring_namespace = var.enable_monitoring == true ? "monitoring" : null
}