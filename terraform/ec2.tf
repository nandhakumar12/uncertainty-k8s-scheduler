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
  tags = {
    Name = "${var.project_name}-control-plane-eip"
  }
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
  user_data              = templatefile("${path.module}/user_data/control_plane.sh", { s3_bucket = aws_s3_bucket.uks_experiment_results.bucket })

  root_block_device {
    volume_size           = 30
    volume_type           = "gp3"
    delete_on_termination = true
    tags = {
      Name = "${var.project_name}-control-plane-disk"
    }
  }

  tags = {
    Name       = "${var.project_name}-control-plane"
    Role       = "ControlPlane"
    K8sVersion = "1.29"
  }

  depends_on = [aws_s3_bucket.uks_experiment_results]
}

resource "aws_instance" "uks_docker_worker" {
  count                  = var.docker_worker_count
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.docker_worker_instance_type
  subnet_id              = aws_subnet.uks_public_subnet[count.index % 2].id
  vpc_security_group_ids = [aws_security_group.uks_docker_worker_sg.id]
  key_name               = aws_key_pair.uks_keypair.key_name
  iam_instance_profile   = data.aws_iam_instance_profile.lab_instance_profile.name
  user_data              = templatefile("${path.module}/user_data/docker_worker.sh", { s3_bucket = aws_s3_bucket.uks_experiment_results.bucket })

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
    tags = {
      Name = "${var.project_name}-docker-worker-${count.index + 1}-disk"
    }
  }

  tags = {
    Name         = "${var.project_name}-docker-worker-0${count.index + 1}"
    Role         = "DockerWorker"
    RuntimeClass = "runc"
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
  user_data              = templatefile("${path.module}/user_data/wasm_worker.sh", { s3_bucket = aws_s3_bucket.uks_experiment_results.bucket })

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
    tags = {
      Name = "${var.project_name}-wasm-worker-disk"
    }
  }

  tags = {
    Name         = "${var.project_name}-wasm-worker-01"
    Role         = "WasmWorker"
    RuntimeClass = "wasmedge"
  }

  depends_on = [aws_instance.uks_control_plane]
}
