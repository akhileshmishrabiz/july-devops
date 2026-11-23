provider "kubernetes" {
  host                   = data.aws_eks_cluster.cluster.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.cluster.certificate_authority[0].data)
  token                  = data.aws_eks_cluster_auth.cluster.token
}


# get the cluster details from where its deployed
data "aws_eks_cluster" "cluster" {
  name = "dev-novbatch26"
}

data "aws_eks_cluster_auth" "cluster" {
  name = "dev-novbatch26"
}


# provider "kubernetes" {
#   config_path = "~/.kube/config"
# }
