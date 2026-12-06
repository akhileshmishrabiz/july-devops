# ArgoCD — deployed on dev only (see locals.deploy_argocd). Prod connects to dev ArgoCD.

# argocd.dev.domian.com
locals {
  alb_group_name = "${var.environmenmt}-julybatch-k8s"
  subdomain      = "argocd.${var.environmenmt}"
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
  # count = var.environmenmt == "dev" : 1:0

  name       = "${var.environmenmt}-argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = "7.7.16"
  namespace  = kubernetes_namespace_v1.argocd[0].metadata[0].name

  set = [
    {
      name  = "fullnameOverride"
      value = "argocd"
    },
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
      "alb.ingress.kubernetes.io/certificate-arn"          = aws_acm_certificate_validation.argocd[0].certificate_arn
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
    aws_acm_certificate_validation.argocd[0],
    helm_release.aws_load_balancer_controller,
  ]

  wait_for_load_balancer = true

  spec {
    ingress_class_name = "alb"

    tls {
      hosts = [
        "${local.subdomain}.${var.domain_name}"
      ]
    }

    rule {
      host = "${local.subdomain}.${var.domain_name}"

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

resource "aws_acm_certificate" "argocd" {
  count             = var.if_argocd_needed ? 1 : 0
  domain_name       = "${local.subdomain}.${var.domain_name}"
  validation_method = "DNS"

  tags = {
    Name = "${local.subdomain}.${var.domain_name}-cert"
  }
}

# Create Route53 record for ACM certificate validation
resource "aws_route53_record" "cert_validation" {
  for_each = var.if_argocd_needed ? {
    for dvo in aws_acm_certificate.argocd[0].domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  } : {}

  allow_overwrite = true
  name            = each.value.name
  records         = [each.value.record]
  ttl             = 60
  type            = each.value.type
  zone_id         = data.aws_route53_zone.main.zone_id
}

# Validate the ACM certificate
resource "aws_acm_certificate_validation" "argocd" {
  count                   = var.if_argocd_needed ? 1 : 0
  certificate_arn         = aws_acm_certificate.argocd[0].arn
  validation_record_fqdns = [for record in aws_route53_record.cert_validation : record.fqdn]
}


output "alb_dns_name" {
  value = var.if_argocd_needed ? kubernetes_ingress_v1.argocd_ingress_tls[0].status[0].load_balancer[0].ingress[0].hostname : null
}

# crete route 53 record app -> alb dns

resource "aws_route53_record" "argocd" {
  count   = var.if_argocd_needed ? 1 : 0
  zone_id = data.aws_route53_zone.main.zone_id
  # route to argocd subdomain "${local.subdomain}.${var.domain_name}"
  name = "${local.subdomain}.${var.domain_name}"

  type = "A"

  alias {
    name                   = kubernetes_ingress_v1.argocd_ingress_tls[0].status[0].load_balancer[0].ingress[0].hostname
    zone_id                = data.aws_lb_hosted_zone_id.alb.id
    evaluate_target_health = true
  }
}



# Canonical hosted zone ID for ALBs in this region (used for the alias record).
# The ALB is shared via group.name, so looking it up by a per-ingress Name tag is unreliable.
data "aws_lb_hosted_zone_id" "alb" {
  load_balancer_type = "application"
}
