variable "environment" {
  description = "Deployment environment (dev, prod, ...). Used as a prefix for every resource name."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be one of: dev, prod."
  }
}

variable "project" {
  description = "Project name, used together with environment to build resource names."
  type        = string
  default     = "novbatch26"
}

variable "app_namespace" {
  default = "devopsdozo"
}

variable "domain_name" {
  default = "livingdevops.org"
}

variable "alb_group_name" {
  default = "julybatch"
}

variable "is_argo_app" {
  default = true
}

variable "argo_endpoint" {
  default = "devopsdozo"
}
