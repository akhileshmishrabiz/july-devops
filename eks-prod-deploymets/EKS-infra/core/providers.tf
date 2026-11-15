provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Environment = var.env
      Project     = "eks-prod-deploymets/EKS-infra/core"
      Terraform   = "true"
    }
  }
}