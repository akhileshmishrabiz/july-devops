# ecr repo for frontend and backend

resource "aws_ecr_repository" "frontend" {
  name = "novbatch26-frontend"
}

resource "aws_ecr_repository" "backend" {
  name = "novbatch26-backend"
}