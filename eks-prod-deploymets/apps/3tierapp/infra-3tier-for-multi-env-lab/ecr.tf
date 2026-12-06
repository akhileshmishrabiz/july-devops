# ecr repo for frontend and backend

resource "aws_ecr_repository" "frontend" {
  name = "${local.name_prefix}-frontend"
}

resource "aws_ecr_repository" "backend" {
  name = "${local.name_prefix}-backend"
}