resource "aws_ecr_repository" "uks_scheduler_workloads" {
  name                 = "${var.project_name}-scheduler-workloads"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name    = "${var.project_name}-scheduler-workloads"
    Purpose = "Research workload container images for Docker and Wasm benchmark pods"
  }
}

resource "aws_ecr_lifecycle_policy" "uks_ecr_lifecycle" {
  repository = aws_ecr_repository.uks_scheduler_workloads.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep only the 10 most recent images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}
