# Cluster B (Edge / Wasm Federation Cluster) — Independent Kubernetes Control Plane + Wasm Worker
# Enables cross-cluster federation and Uncertainty Budget enforcement alongside Cluster A (Cloud).

resource "aws_eip" "uks_cluster_b_eip" {
  count  = var.enable_multi_cluster ? 1 : 0
  domain = "vpc"
  tags = {
    Name    = "${var.project_name}-cluster-b-cp-eip"
    Cluster = "cluster-b-edge"
  }
}

resource "aws_eip_association" "uks_cluster_b_eip_assoc" {
  count         = var.enable_multi_cluster ? 1 : 0
  instance_id   = aws_instance.uks_cluster_b_control_plane[0].id
  allocation_id = aws_eip.uks_cluster_b_eip[0].id
}

resource "aws_instance" "uks_cluster_b_control_plane" {
  count                  = var.enable_multi_cluster ? 1 : 0
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.cluster_b_instance_type
  subnet_id              = aws_subnet.uks_public_subnet[1].id
  vpc_security_group_ids = [aws_security_group.uks_control_plane_sg.id]
  key_name               = aws_key_pair.uks_keypair.key_name
  iam_instance_profile   = data.aws_iam_instance_profile.lab_instance_profile.name
  user_data              = templatefile("${path.module}/user_data/cluster_b_control_plane.sh", { s3_bucket = aws_s3_bucket.uks_experiment_results.bucket })

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
  }

  tags = {
    Name    = "${var.project_name}-cluster-b-control-plane"
    Role    = "FederationEdgeControlPlane"
    Cluster = "cluster-b-edge"
  }

  depends_on = [aws_s3_bucket.uks_experiment_results]
}

resource "aws_instance" "uks_cluster_b_wasm_worker" {
  count                  = var.enable_multi_cluster ? 1 : 0
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.cluster_b_instance_type
  subnet_id              = aws_subnet.uks_public_subnet[1].id
  vpc_security_group_ids = [aws_security_group.uks_wasm_worker_sg.id]
  key_name               = aws_key_pair.uks_keypair.key_name
  iam_instance_profile   = data.aws_iam_instance_profile.lab_instance_profile.name
  user_data              = templatefile("${path.module}/user_data/cluster_b_wasm_worker.sh", { s3_bucket = aws_s3_bucket.uks_experiment_results.bucket })

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
  }

  tags = {
    Name         = "${var.project_name}-cluster-b-wasm-worker"
    Role         = "FederationEdgeWasmWorker"
    Cluster      = "cluster-b-edge"
    RuntimeClass = "wasmedge"
  }

  depends_on = [aws_instance.uks_cluster_b_control_plane]
}

output "cluster_b_control_plane_ip" {
  description = "Public IP of Cluster B (Edge Federation) Control Plane"
  value       = var.enable_multi_cluster ? aws_eip.uks_cluster_b_eip[0].public_ip : "disabled"
}

output "cluster_b_wasm_worker_ip" {
  description = "Public IP of Cluster B Wasm Worker"
  value       = var.enable_multi_cluster ? aws_instance.uks_cluster_b_wasm_worker[0].public_ip : "disabled"
}
