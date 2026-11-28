variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Short prefix for all resource names"
  type        = string
  default     = "uks"
}

variable "project_full_name" {
  description = "Full project name for tags"
  type        = string
  default     = "Uncertainty-Aware-Kubernetes-Scheduler"
}

variable "owner" {
  description = "Owner tag"
  type        = string
  default     = "Nandhakumar-Thangaraju"
}

variable "institution" {
  description = "Institution tag"
  type        = string
  default     = "NCI-MSc-CloudComputing"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "CIDRs for public subnets"
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "private_subnet_cidrs" {
  description = "CIDRs for private subnets"
  type        = list(string)
  default     = ["10.0.11.0/24", "10.0.12.0/24"]
}

variable "availability_zones" {
  description = "AZs to use"
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]
}

variable "control_plane_instance_type" {
  description = "EC2 type for the control plane"
  type        = string
  default     = "t3.medium"
}

variable "docker_worker_instance_type" {
  description = "EC2 type for Docker workers"
  type        = string
  default     = "t3.medium"
}

variable "wasm_worker_instance_type" {
  description = "EC2 type for the Wasm worker"
  type        = string
  default     = "t3.small"
}

variable "docker_worker_count" {
  description = "Number of Docker worker nodes"
  type        = number
  default     = 2
}

variable "ami_id" {
  description = "Ubuntu 22.04 AMI ID"
  type        = string
  default     = "ami-0c02fb55956c7d316"
}

variable "key_pair_name" {
  description = "EC2 key pair name"
  type        = string
  default     = "uks-research-keypair"
}

variable "s3_results_bucket" {
  description = "S3 bucket for experiment results"
  type        = string
  default     = "uks-experiment-results-nci"
}

variable "enable_multi_cluster" {
  description = "Provision Cluster B (Edge/Wasm Federation Cluster) alongside Cluster A (Cloud)"
  type        = bool
  default     = true
}

variable "cluster_b_instance_type" {
  description = "EC2 instance type for Cluster B control plane and edge Wasm worker"
  type        = string
  default     = "t3.small"
}
