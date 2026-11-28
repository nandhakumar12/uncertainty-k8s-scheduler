# Add-on Cluster B (Edge / Wasm Federation Cluster) into Existing Cluster A VPC
# Uses existing VPC, Subnet, Security Groups, KeyPair, LabInstanceProfile, and S3 bucket
# so it deploys cleanly alongside an already-running Cluster A without resource conflicts.

terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
  default_tags {
    tags = {
      Project     = "Uncertainty-Aware-Kubernetes-Scheduler"
      Owner       = "Nandhakumar-Thangaraju"
      ManagedBy   = "Terraform"
      Cluster     = "cluster-b-edge"
    }
  }
}

variable "aws_region" {
  default = "us-east-1"
}

variable "s3_bucket" {
  default = "uks-experiment-results-nci-2026"
}

variable "key_pair_name" {
  default = "uks-research-keypair"
}

variable "instance_type" {
  default = "t3.small"
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

data "aws_instance" "cluster_a_cp" {
  filter {
    name   = "tag:Name"
    values = ["uks-control-plane"]
  }
  filter {
    name   = "instance-state-name"
    values = ["running"]
  }
}

data "aws_subnet" "cp_subnet" {
  id = data.aws_instance.cluster_a_cp.subnet_id
}

data "aws_subnet" "public_b" {
  vpc_id = data.aws_subnet.cp_subnet.vpc_id
  filter {
    name   = "tag:Name"
    values = ["uks-public-subnet-2"]
  }
}

data "aws_security_group" "cp_sg" {
  vpc_id = data.aws_subnet.cp_subnet.vpc_id
  name   = "uks-control-plane-sg"
}

data "aws_security_group" "wasm_sg" {
  vpc_id = data.aws_subnet.cp_subnet.vpc_id
  name   = "uks-wasm-worker-sg"
}

data "aws_iam_instance_profile" "lab_profile" {
  name = "LabInstanceProfile"
}

resource "aws_eip" "cluster_b_eip" {
  domain = "vpc"
  tags   = { Name = "uks-cluster-b-cp-eip" }
}

resource "aws_instance" "cluster_b_control_plane" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = data.aws_subnet.public_b.id
  vpc_security_group_ids = [data.aws_security_group.cp_sg.id]
  key_name               = var.key_pair_name
  iam_instance_profile   = data.aws_iam_instance_profile.lab_profile.name
  user_data              = templatefile("${path.module}/../terraform/user_data/cluster_b_control_plane.sh", { s3_bucket = var.s3_bucket })

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
  }

  tags = {
    Name = "uks-cluster-b-control-plane"
    Role = "FederationEdgeControlPlane"
    OS   = "Ubuntu-22.04"
  }
}

resource "aws_eip_association" "cluster_b_eip_assoc" {
  instance_id   = aws_instance.cluster_b_control_plane.id
  allocation_id = aws_eip.cluster_b_eip.id
}

resource "aws_instance" "cluster_b_wasm_worker" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = data.aws_subnet.public_b.id
  vpc_security_group_ids = [data.aws_security_group.wasm_sg.id]
  key_name               = var.key_pair_name
  iam_instance_profile   = data.aws_iam_instance_profile.lab_profile.name
  user_data              = templatefile("${path.module}/../terraform/user_data/cluster_b_wasm_worker.sh", { s3_bucket = var.s3_bucket })

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
  }

  tags = {
    Name         = "uks-cluster-b-wasm-worker"
    Role         = "FederationEdgeWasmWorker"
    RuntimeClass = "wasmedge"
    OS           = "Ubuntu-22.04"
  }

  depends_on = [aws_instance.cluster_b_control_plane]
}

output "cluster_b_control_plane_ip" {
  value = aws_eip.cluster_b_eip.public_ip
}

output "cluster_b_wasm_worker_ip" {
  value = aws_instance.cluster_b_wasm_worker.public_ip
}

output "fetch_cluster_b_kubeconfig" {
  value = "aws s3 cp s3://${var.s3_bucket}/cluster-b/kubeconfig.yaml ./cluster-b-kubeconfig.yaml"
}
