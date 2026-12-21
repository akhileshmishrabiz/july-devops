variable "eks_cluster_name" {
  default = "novbatch26"
}

variable "awsloadbalancercontroller_sa" {
  default = "aws-load-balancer-controller"
}

variable "environmenmt" {
  default = "dev"
}


variable "if_argocd_needed" {
  description = "if argocd is needed then true else false"
}

variable "argocd_namespace" {
  default = "argocd"
}

variable "domain_name" {
  default = "livingdevops.org"
}


variable "enable_monitoring" {
  description = "Deploy kube-prometheus-stack + Loki on this cluster. Defaults to true only when env == platform_env (dev)."
  type        = bool
  default     = null
  nullable    = true
}


variable "karpenter_namespace" {
  default = "kube-system"
}

variable "karpenter_sa" {
  default = "karpenter"
}

variable "karpenter_version" {
  default = "1.5.0"
}
