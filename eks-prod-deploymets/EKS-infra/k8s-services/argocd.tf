# ArgoCD — deployed on dev only (see locals.deploy_argocd). Prod connects to dev ArgoCD.

locals {
  alb_group_name = "julybatch"
  subdomain   = "${var.environmenmt}-argocd"
}


resource "kubernetes_namespace_v1" "argocd" {
  count = var.if_argocd_needed ? 1 : 0
  # count = condition ? true_value : false_value

  metadata {
    name = var.argocd_namespace
  }
}

resource "helm_release" "argocd" {
  count = var.if_argocd_needed ? 1 : 0

  name       = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = "7.7.16"
  namespace  = kubernetes_namespace_v1.argocd[0].metadata[0].name

  set = [
    {
      name  = "server.service.type"
      value = "ClusterIP"
    },
    {
      name  = "configs.params.server\\.insecure"
      value = "true"
    }
  ]
}

resource "kubernetes_ingress_v1" "argocd_ingress_tls" {
  count = var.if_argocd_needed ? 1 : 0

  metadata {
    name      = "${var.environmenmt}-argocd-ingress"
    namespace = var.argocd_namespace
    annotations = {
      "alb.ingress.kubernetes.io/scheme"                   = "internet-facing"
      "alb.ingress.kubernetes.io/target-type"              = "ip"
      "alb.ingress.kubernetes.io/listen-ports"             = "[{\"HTTP\": 80}, {\"HTTPS\": 443}]"
      "alb.ingress.kubernetes.io/ssl-redirect"             = "443"
      "alb.ingress.kubernetes.io/certificate-arn"          = ""
      "alb.ingress.kubernetes.io/healthcheck-path"         = "/"
      "alb.ingress.kubernetes.io/healthcheck-protocol"     = "HTTP"
      "alb.ingress.kubernetes.io/load-balancer-attributes" = "idle_timeout.timeout_seconds=60"
      "alb.ingress.kubernetes.io/tags"                     = "Environment=${var.environmenmt},ManagedBy=Terraform,Name=${local.subdomain}-ingress"
      "alb.ingress.kubernetes.io/group.name"               = local.alb_group_name
    }
  }

  depends_on = [
    kubernetes_namespace_v1.argocd[0],
    helm_release.argocd[0],
    aws_acm_certificate_validation.app[0],
  ]

  spec {
    ingress_class_name = "alb"

    tls {
      hosts = [
        "argocd.${local.subdomain}.${var.domain_name}"
      ]
    }

    rule {
      host = "argocd.${local.subdomain}.${var.domain_name}"

      http {
        path {
          path      = "/"
          path_type = "Prefix"
          backend {
            service {
              name = "argocd-server"
              port {
                number = 80
              }
            }
          }
        }
      }
    }
  }
}



data "aws_route53_zone" "main" {
  name         = var.domain_name
  private_zone = false
}

# Create the certificate

resource "aws_acm_certificate" "app" {
  domain_name       = "${local.subdomain}.${var.domain_name}"
  validation_method = "DNS"

  tags = {
    Name = "${local.subdomain}-cert"
  }
}

# Create Route53 record for ACM certificate validation
resource "aws_route53_record" "cert_validation" {
  for_each = {
    for dvo in aws_acm_certificate.app.domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  }

  allow_overwrite = true
  name            = each.value.name
  records         = [each.value.record]
  ttl             = 60
  type            = each.value.type
  zone_id         = data.aws_route53_zone.main.zone_id
}

# Validate the ACM certificate
resource "aws_acm_certificate_validation" "app" {
  certificate_arn         = aws_acm_certificate.app.arn
  validation_record_fqdns = [for record in aws_route53_record.cert_validation : record.fqdn]
}


output "alb_dns_name" {
  value = kubernetes_ingress_v1.app_ingress_tls.status[0].load_balancer[0].ingress[0].hostname
}

# crete route 53 record app -> alb dns

resource "aws_route53_record" "app" {
  zone_id = data.aws_route53_zone.main.zone_id
  name    = "${local.subdomain}.${var.domain_name}"
  type    = "A"

  alias {
    name                   = kubernetes_ingress_v1.app_ingress_tls.status[0].load_balancer[0].ingress[0].hostname
    # name = data.aws_lb.ingress.dns_name
    zone_id                = data.aws_lb.ingress.zone_id
    evaluate_target_health = true
  }
}



data "aws_lb" "ingress" {
  tags = {
    Name = "${local.subdomain}-ingress"
    # kubernetes_ingress_v1.app_ingress_tls.name
  }

  depends_on = [kubernetes_ingress_v1.app_ingress_tls]
}