#!/bin/bash
# UKS Research — Cleaned Syntax (No single-line semicolons in HCL)
# Run: bash ~/setup.sh

set -e
echo "======================================================"
echo " UKS Research — Rebuilding with Ubuntu 22.04..."
echo "======================================================"

cd ~
if ! command -v terraform &>/dev/null; then
  wget -q https://releases.hashicorp.com/terraform/1.6.6/terraform_1.6.6_linux_amd64.zip
  unzip -q -o terraform_1.6.6_linux_amd64.zip
  sudo mv terraform /usr/local/bin/
fi
echo "Terraform version: $(terraform -version | head -1)"

rm -rf ~/uks-research
mkdir -p ~/uks-research/user_data
mkdir -p ~/uks-research/k8s-manifests/phase1-default-scheduler
mkdir -p ~/uks-research/k8s-manifests/phase2-wasm
cd ~/uks-research

# ── variables.tf ─────────────────────────────────────────────────────────────
cat > variables.tf << 'EOF'
variable "aws_region" {
  default = "us-east-1"
}
variable "project_name" {
  default = "uks"
}
variable "project_full_name" {
  default = "Uncertainty-Aware-Kubernetes-Scheduler"
}
variable "owner" {
  default = "Nandhakumar-Thangaraju"
}
variable "institution" {
  default = "NCI-MSc-CloudComputing"
}
variable "vpc_cidr" {
  default = "10.0.0.0/16"
}
variable "public_subnet_cidrs" {
  type    = list(string)
  default = ["10.0.1.0/24", "10.0.2.0/24"]
}
variable "private_subnet_cidrs" {
  type    = list(string)
  default = ["10.0.11.0/24", "10.0.12.0/24"]
}
variable "availability_zones" {
  type    = list(string)
  default = ["us-east-1a", "us-east-1b"]
}
variable "control_plane_instance_type" {
  default = "t3.medium"
}
variable "docker_worker_instance_type" {
  default = "t3.medium"
}
variable "wasm_worker_instance_type" {
  default = "t3.small"
}
variable "docker_worker_count" {
  default = 2
}
variable "key_pair_name" {
  default = "uks-research-keypair"
}
EOF

# ── main.tf ──────────────────────────────────────────────────────────────────
cat > main.tf << 'EOF'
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
      version = "~> 2.0"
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
EOF

# ── vpc.tf ───────────────────────────────────────────────────────────────────
cat > vpc.tf << 'EOF'
resource "aws_vpc" "uks_research_vpc" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags = { Name = "${var.project_name}-research-vpc" }
}

resource "aws_internet_gateway" "uks_igw" {
  vpc_id = aws_vpc.uks_research_vpc.id
  tags   = { Name = "${var.project_name}-igw" }
}

resource "aws_subnet" "uks_public_subnet" {
  count                   = length(var.public_subnet_cidrs)
  vpc_id                  = aws_vpc.uks_research_vpc.id
  cidr_block              = var.public_subnet_cidrs[count.index]
  availability_zone       = var.availability_zones[count.index]
  map_public_ip_on_launch = true
  tags = {
    Name = "${var.project_name}-public-subnet-${count.index + 1}"
    Tier = "Public"
  }
}

resource "aws_subnet" "uks_private_subnet" {
  count             = length(var.private_subnet_cidrs)
  vpc_id            = aws_vpc.uks_research_vpc.id
  cidr_block        = var.private_subnet_cidrs[count.index]
  availability_zone = var.availability_zones[count.index]
  tags = {
    Name = "${var.project_name}-private-subnet-${count.index + 1}"
    Tier = "Private"
  }
}

resource "aws_route_table" "uks_public_rt" {
  vpc_id = aws_vpc.uks_research_vpc.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.uks_igw.id
  }
  tags = { Name = "${var.project_name}-public-rt" }
}

resource "aws_route_table_association" "uks_public_rta" {
  count          = length(var.public_subnet_cidrs)
  subnet_id      = aws_subnet.uks_public_subnet[count.index].id
  route_table_id = aws_route_table.uks_public_rt.id
}
EOF

# ── security_groups.tf (proper multi-line HCL, zero semicolons) ──────────────
cat > security_groups.tf << 'EOF'
resource "aws_security_group" "uks_control_plane_sg" {
  name        = "${var.project_name}-control-plane-sg"
  description = "K8s control plane ports"
  vpc_id      = aws_vpc.uks_research_vpc.id

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "K8s API Server"
    from_port   = 6443
    to_port     = 6443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "etcd"
    from_port   = 2379
    to_port     = 2380
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "kubelet"
    from_port   = 10250
    to_port     = 10250
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "ctrl-mgr"
    from_port   = 10257
    to_port     = 10257
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "scheduler"
    from_port   = 10259
    to_port     = 10259
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Flannel VXLAN"
    from_port   = 8472
    to_port     = 8472
    protocol    = "udp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "NodePort"
    from_port   = 30000
    to_port     = 32767
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "All out"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-control-plane-sg"
    Role = "ControlPlane"
  }
}

resource "aws_security_group" "uks_docker_worker_sg" {
  name        = "${var.project_name}-docker-worker-sg"
  description = "K8s Docker worker ports"
  vpc_id      = aws_vpc.uks_research_vpc.id

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "kubelet"
    from_port   = 10250
    to_port     = 10250
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "NodePort"
    from_port   = 30000
    to_port     = 32767
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "Flannel"
    from_port   = 8472
    to_port     = 8472
    protocol    = "udp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Intra-VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    description = "All out"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-docker-worker-sg"
    Role = "DockerWorker"
  }
}

resource "aws_security_group" "uks_wasm_worker_sg" {
  name        = "${var.project_name}-wasm-worker-sg"
  description = "K8s WasmEdge worker ports"
  vpc_id      = aws_vpc.uks_research_vpc.id

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "kubelet"
    from_port   = 10250
    to_port     = 10250
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "NodePort"
    from_port   = 30000
    to_port     = 32767
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "Flannel"
    from_port   = 8472
    to_port     = 8472
    protocol    = "udp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Intra-VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    description = "All out"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-wasm-worker-sg"
    Role = "WasmWorker"
  }
}
EOF

# ── iam.tf ───────────────────────────────────────────────────────────────────
cat > iam.tf << 'EOF'
data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

data "aws_iam_instance_profile" "lab_instance_profile" {
  name = "LabInstanceProfile"
}
EOF

# ── ecr.tf ───────────────────────────────────────────────────────────────────
cat > ecr.tf << 'EOF'
resource "aws_ecr_repository" "uks_scheduler_workloads" {
  name                 = "${var.project_name}-scheduler-workloads"
  image_tag_mutability = "MUTABLE"
  image_scanning_configuration { scan_on_push = true }
  tags = { Name = "${var.project_name}-scheduler-workloads" }
}

resource "aws_ecr_lifecycle_policy" "uks_ecr_lp" {
  repository = aws_ecr_repository.uks_scheduler_workloads.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep 10 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
  })
}
EOF

# ── user_data/control_plane.sh ───────────────────────────────────────────────
cat > user_data/control_plane.sh << 'EOF'
#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/uks-setup.log | logger -t uks-setup) 2>&1

apt-get update -y
apt-get install -y apt-transport-https ca-certificates curl gnupg lsb-release jq

swapoff -a && sed -i '/swap/d' /etc/fstab
modprobe overlay && modprobe br_netfilter
printf "overlay\nbr_netfilter\n" > /etc/modules-load.d/k8s.conf
printf "net.bridge.bridge-nf-call-iptables=1\nnet.ipv4.ip_forward=1\n" > /etc/sysctl.d/k8s.conf
sysctl --system

curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /usr/share/keyrings/docker.gpg
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" > /etc/apt/sources.list.d/docker.list
apt-get update -y && apt-get install -y containerd.io
mkdir -p /etc/containerd && containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl restart containerd && systemctl enable containerd

curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.29/deb/Release.key | gpg --dearmor -o /etc/apt/keyrings/kubernetes.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes.gpg] https://pkgs.k8s.io/core:/stable:/v1.29/deb/ /" > /etc/apt/sources.list.d/kubernetes.list
apt-get update -y && apt-get install -y kubelet=1.29.0-1.1 kubeadm=1.29.0-1.1 kubectl=1.29.0-1.1
apt-mark hold kubelet kubeadm kubectl && systemctl enable kubelet

PRIVATE_IP=$(curl -s http://169.254.169.254/latest/meta-data/local-ipv4)
PUBLIC_IP=$(curl -s http://169.254.169.254/latest/meta-data/public-ipv4)

kubeadm init \
  --token "abcdef.0123456789abcdef" \
  --token-ttl 0 \
  --apiserver-advertise-address="$PRIVATE_IP" \
  --apiserver-cert-extra-sans="$PUBLIC_IP" \
  --pod-network-cidr=10.244.0.0/16 \
  --node-name=uks-control-plane \
  --ignore-preflight-errors=NumCPU 2>&1 | tee /var/log/kubeadm-init.log

mkdir -p /home/ubuntu/.kube && cp /etc/kubernetes/admin.conf /home/ubuntu/.kube/config && chown ubuntu:ubuntu /home/ubuntu/.kube/config
export KUBECONFIG=/etc/kubernetes/admin.conf
echo "export KUBECONFIG=/etc/kubernetes/admin.conf" >> /root/.bashrc

kubectl apply -f https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml
echo "Control Plane Bootstrap COMPLETE -- $(date)"
EOF

# ── user_data/docker_worker.sh ───────────────────────────────────────────────
cat > user_data/docker_worker.sh << 'EOF'
#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/uks-worker.log | logger -t uks-worker) 2>&1

CP_IP="${CONTROL_PLANE_IP}"

apt-get update -y && apt-get install -y apt-transport-https ca-certificates curl gnupg lsb-release jq
swapoff -a && sed -i '/swap/d' /etc/fstab
modprobe overlay && modprobe br_netfilter
printf "net.bridge.bridge-nf-call-iptables=1\nnet.ipv4.ip_forward=1\n" > /etc/sysctl.d/k8s.conf
sysctl --system

curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /usr/share/keyrings/docker.gpg
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" > /etc/apt/sources.list.d/docker.list
apt-get update -y && apt-get install -y containerd.io
mkdir -p /etc/containerd && containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl restart containerd && systemctl enable containerd

curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.29/deb/Release.key | gpg --dearmor -o /etc/apt/keyrings/kubernetes.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes.gpg] https://pkgs.k8s.io/core:/stable:/v1.29/deb/ /" > /etc/apt/sources.list.d/kubernetes.list
apt-get update -y && apt-get install -y kubelet=1.29.0-1.1 kubeadm=1.29.0-1.1 kubectl=1.29.0-1.1
apt-mark hold kubelet kubeadm kubectl && systemctl enable kubelet

echo "Waiting for control plane at $CP_IP:6443..."
while ! nc -z -v -w5 "$CP_IP" 6443 2>/dev/null; do
  sleep 10
done
sleep 15

NODE_ID=$(hostname | md5sum | cut -c1-4)
kubeadm join "$CP_IP:6443" \
  --token "abcdef.0123456789abcdef" \
  --discovery-token-unsafe-skip-ca-verification \
  --node-name "uks-docker-worker-$NODE_ID"

echo "Docker Worker joined -- $(date)"
EOF

# ── user_data/wasm_worker.sh ─────────────────────────────────────────────────
cat > user_data/wasm_worker.sh << 'EOF'
#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/uks-wasm.log | logger -t uks-wasm) 2>&1

CP_IP="${CONTROL_PLANE_IP}"

apt-get update -y && apt-get install -y apt-transport-https ca-certificates curl gnupg lsb-release jq
swapoff -a && sed -i '/swap/d' /etc/fstab
modprobe overlay && modprobe br_netfilter
printf "net.bridge.bridge-nf-call-iptables=1\nnet.ipv4.ip_forward=1\n" > /etc/sysctl.d/k8s.conf
sysctl --system

curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /usr/share/keyrings/docker.gpg
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" > /etc/apt/sources.list.d/docker.list
apt-get update -y && apt-get install -y containerd.io

curl -sSf https://raw.githubusercontent.com/WasmEdge/WasmEdge/master/utils/install.sh | bash -s -- --version 0.13.5
source /root/.wasmedge/env && ln -sf /root/.wasmedge/bin/wasmedge /usr/local/bin/wasmedge

curl -LO "https://github.com/containerd/runwasi/releases/download/v0.4.0/containerd-shim-wasmedge-linux-x86_64.tar.gz"
tar -C /usr/local/bin -xzf containerd-shim-wasmedge-linux-x86_64.tar.gz
chmod +x /usr/local/bin/containerd-shim-wasmedge-v1

mkdir -p /etc/containerd && containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
printf '\n[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.wasmedge]\n  runtime_type = "io.containerd.wasmedge.v1"\n' >> /etc/containerd/config.toml
systemctl restart containerd && systemctl enable containerd

curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.29/deb/Release.key | gpg --dearmor -o /etc/apt/keyrings/kubernetes.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes.gpg] https://pkgs.k8s.io/core:/stable:/v1.29/deb/ /" > /etc/apt/sources.list.d/kubernetes.list
apt-get update -y && apt-get install -y kubelet=1.29.0-1.1 kubeadm=1.29.0-1.1 kubectl=1.29.0-1.1
apt-mark hold kubelet kubeadm kubectl && systemctl enable kubelet

echo "Waiting for control plane at $CP_IP:6443..."
while ! nc -z -v -w5 "$CP_IP" 6443 2>/dev/null; do
  sleep 10
done
sleep 15

kubeadm join "$CP_IP:6443" \
  --token "abcdef.0123456789abcdef" \
  --discovery-token-unsafe-skip-ca-verification \
  --node-name "uks-wasm-worker-01"

echo "WASM Worker joined -- $(date)"
EOF

# ── ec2.tf (Ubuntu 22.04 AMI) ────────────────────────────────────────────────
cat > ec2.tf << 'EOF'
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

resource "aws_eip" "uks_control_plane_eip" {
  domain = "vpc"
  tags   = { Name = "uks-control-plane-eip" }
}

resource "aws_eip_association" "uks_eip_assoc" {
  instance_id   = aws_instance.uks_control_plane.id
  allocation_id = aws_eip.uks_control_plane_eip.id
}

resource "aws_instance" "uks_control_plane" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.control_plane_instance_type
  subnet_id              = aws_subnet.uks_public_subnet[0].id
  vpc_security_group_ids = [aws_security_group.uks_control_plane_sg.id]
  key_name               = aws_key_pair.uks_keypair.key_name
  iam_instance_profile   = data.aws_iam_instance_profile.lab_instance_profile.name
  user_data              = file("${path.module}/user_data/control_plane.sh")

  root_block_device {
    volume_size           = 30
    volume_type           = "gp3"
    delete_on_termination = true
    tags                  = { Name = "uks-control-plane-disk" }
  }

  tags = {
    Name       = "uks-control-plane"
    Role       = "ControlPlane"
    K8sVersion = "1.29"
    OS         = "Ubuntu-22.04"
  }
}

resource "aws_instance" "uks_docker_worker" {
  count                  = var.docker_worker_count
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.docker_worker_instance_type
  subnet_id              = aws_subnet.uks_public_subnet[count.index % 2].id
  vpc_security_group_ids = [aws_security_group.uks_docker_worker_sg.id]
  key_name               = aws_key_pair.uks_keypair.key_name
  iam_instance_profile   = data.aws_iam_instance_profile.lab_instance_profile.name
  user_data = replace(
    file("${path.module}/user_data/docker_worker.sh"),
    "$${CONTROL_PLANE_IP}",
    aws_instance.uks_control_plane.private_ip
  )

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
    tags                  = { Name = "uks-docker-worker-${count.index + 1}-disk" }
  }

  tags = {
    Name         = "uks-docker-worker-0${count.index + 1}"
    Role         = "DockerWorker"
    RuntimeClass = "runc"
    OS           = "Ubuntu-22.04"
  }

  depends_on = [aws_instance.uks_control_plane]
}

resource "aws_instance" "uks_wasm_worker" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.wasm_worker_instance_type
  subnet_id              = aws_subnet.uks_public_subnet[1].id
  vpc_security_group_ids = [aws_security_group.uks_wasm_worker_sg.id]
  key_name               = aws_key_pair.uks_keypair.key_name
  iam_instance_profile   = data.aws_iam_instance_profile.lab_instance_profile.name
  user_data = replace(
    file("${path.module}/user_data/wasm_worker.sh"),
    "$${CONTROL_PLANE_IP}",
    aws_instance.uks_control_plane.private_ip
  )

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
    tags                  = { Name = "uks-wasm-worker-disk" }
  }

  tags = {
    Name         = "uks-wasm-worker-01"
    Role         = "WasmWorker"
    RuntimeClass = "wasmedge"
    OS           = "Ubuntu-22.04"
  }

  depends_on = [aws_instance.uks_control_plane]
}
EOF

# ── outputs.tf ───────────────────────────────────────────────────────────────
cat > outputs.tf << 'EOF'
output "control_plane_public_ip"  { value = aws_eip.uks_control_plane_eip.public_ip }
output "docker_worker_public_ips" { value = aws_instance.uks_docker_worker[*].public_ip }
output "wasm_worker_public_ip"    { value = aws_instance.uks_wasm_worker.public_ip }
output "ecr_repository_url"       { value = aws_ecr_repository.uks_scheduler_workloads.repository_url }
output "ssh_control_plane"        { value = "ssh -i uks-research-keypair.pem ubuntu@${aws_eip.uks_control_plane_eip.public_ip}" }
EOF

echo ""
echo "======================================================"
echo " Initializing Terraform..."
echo "======================================================"
terraform init

echo ""
echo "======================================================"
echo " Applying with Ubuntu 22.04 AMI..."
echo "======================================================"
terraform apply -auto-approve

echo ""
echo "======================================================"
echo " FINISHED! Cluster is building on Ubuntu 22.04."
echo "======================================================"
