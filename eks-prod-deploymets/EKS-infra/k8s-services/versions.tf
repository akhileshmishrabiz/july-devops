terraform {
  required_version = "= 1.16.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.0"
    }

    argocd = {
      source  = "argoproj-labs/argocd"
      version = "7.16.0"
    }

     helm = {
      source  = "hashicorp/helm"
      version = "3.1.1"
    }
  }
}


terraform {
  backend "s3" {
  }
}