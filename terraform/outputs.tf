output "control_plane_public_ip" {
  description = "Public IP of the Kubernetes control plane"
  value       = aws_eip.uks_control_plane_eip.public_ip
}

output "control_plane_private_ip" {
  description = "Private IP of the control plane"
  value       = aws_instance.uks_control_plane.private_ip
}

output "docker_worker_public_ips" {
  description = "Public IPs of the Docker worker nodes"
  value       = aws_instance.uks_docker_worker[*].public_ip
}

output "wasm_worker_public_ip" {
  description = "Public IP of the WasmEdge worker node"
  value       = aws_instance.uks_wasm_worker.public_ip
}

output "ecr_repository_url" {
  description = "ECR URL for pushing research workload images"
  value       = aws_ecr_repository.uks_scheduler_workloads.repository_url
}

output "s3_results_bucket" {
  description = "S3 bucket for experiment output files"
  value       = aws_s3_bucket.uks_experiment_results.bucket
}

output "ssh_control_plane" {
  description = "SSH into control plane"
  value       = "ssh -i uks-research-keypair.pem ubuntu@${aws_eip.uks_control_plane_eip.public_ip}"
}

output "ssh_commands_docker_workers" {
  description = "SSH into each Docker worker"
  value = [
    for i, inst in aws_instance.uks_docker_worker :
    "ssh -i uks-research-keypair.pem ubuntu@${inst.public_ip}"
  ]
}

output "ssh_command_wasm_worker" {
  description = "SSH into the Wasm worker"
  value       = "ssh -i uks-research-keypair.pem ubuntu@${aws_instance.uks_wasm_worker.public_ip}"
}

output "kubeconfig_retrieval_command" {
  description = "Copy kubeconfig from control plane after apply"
  value       = "scp -i uks-research-keypair.pem ubuntu@${aws_eip.uks_control_plane_eip.public_ip}:/home/ubuntu/.kube/config ./uks-kubeconfig.yaml && export KUBECONFIG=./uks-kubeconfig.yaml"
}
