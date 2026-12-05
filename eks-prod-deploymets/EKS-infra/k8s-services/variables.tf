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