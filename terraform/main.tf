terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = var.project_full_name
      Owner       = var.owner
      Institution = var.institution
      ManagedBy   = "Terraform"
      Environment = "Research"
    }
  }
}

data "aws_caller_identity" "current" {}

resource "tls_private_key" "uks_key" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "aws_key_pair" "uks_keypair" {
  key_name   = var.key_pair_name
  public_key = tls_private_key.uks_key.public_key_openssh

  tags = {
    Name = "${var.project_name}-research-keypair"
  }
}

resource "local_file" "private_key" {
  content         = tls_private_key.uks_key.private_key_pem
  filename        = "${path.module}/uks-research-keypair.pem"
  file_permission = "0400"
}
