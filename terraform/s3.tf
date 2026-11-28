resource "aws_s3_bucket" "uks_experiment_results" {
  bucket        = var.s3_results_bucket
  force_destroy = true
  tags = {
    Name    = "${var.project_name}-experiment-results"
    Purpose = "Scheduler experiment result storage"
  }
}

resource "aws_s3_bucket_public_access_block" "uks_s3_block" {
  bucket                  = aws_s3_bucket.uks_experiment_results.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "cluster_folder" {
  bucket  = aws_s3_bucket.uks_experiment_results.id
  key     = "cluster/"
  content = ""
}

resource "aws_s3_object" "phase1_folder" {
  bucket  = aws_s3_bucket.uks_experiment_results.id
  key     = "results/phase1-default-scheduler/"
  content = ""
}

resource "aws_s3_object" "phase2_folder" {
  bucket  = aws_s3_bucket.uks_experiment_results.id
  key     = "results/phase2-deterministic-ml-scheduler/"
  content = ""
}

resource "aws_s3_object" "phase3_folder" {
  bucket  = aws_s3_bucket.uks_experiment_results.id
  key     = "results/phase3-uncertainty-bnn-scheduler/"
  content = ""
}
