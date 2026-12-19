provider "kubernetes" {
  host                   = data.aws_eks_cluster.cluster.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.cluster.certificate_authority[0].data)
  token                  = data.aws_eks_cluster_auth.cluster.token
}

provider "helm" {
  kubernetes = {
    host                   = data.aws_eks_cluster.cluster.endpoint
    cluster_ca_certificate = base64decode(data.aws_eks_cluster.cluster.certificate_authority[0].data)
    token                  = data.aws_eks_cluster_auth.cluster.token
  }
}

# ArgoCD on the dev cluster (behind the ALB ingress, so use grpc-web over 443)
provider "argocd" {
  server_addr = local.argocd_server_addr
  username    = local.argocd_username
  password    = local.argocd_password
  grpc_web    = true
}

# get the cluster details from where its deployed
data "aws_eks_cluster" "cluster" {
  name = local.cluster_name
}

data "aws_eks_cluster_auth" "cluster" {
  name = local.cluster_name
}


# provider "kubernetes" {
#   config_path = "~/.kube/config"
# }

provider "aws" {
  region = "ap-south-1"

  default_tags {
    tags = local.common_tags
  }
}
