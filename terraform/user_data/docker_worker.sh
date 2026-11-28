#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/uks-worker-setup.log | logger -t uks-worker) 2>&1

echo "Starting Docker worker setup..."

apt-get update -y
apt-get install -y apt-transport-https ca-certificates curl gnupg \
    lsb-release awscli jq python3 python3-pip

swapoff -a
sed -i '/swap/d' /etc/fstab

cat <<EOF > /etc/modules-load.d/k8s.conf
overlay
br_netfilter
EOF
modprobe overlay
modprobe br_netfilter

cat <<EOF > /etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sysctl --system

curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /usr/share/keyrings/docker-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/docker-archive-keyring.gpg] \
  https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" > /etc/apt/sources.list.d/docker.list
apt-get update -y
apt-get install -y containerd.io docker-ce docker-ce-cli
systemctl enable --now docker
usermod -aG docker ubuntu

mkdir -p /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl restart containerd
systemctl enable containerd

curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.29/deb/Release.key | \
  gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] \
  https://pkgs.k8s.io/core:/stable:/v1.29/deb/ /" > /etc/apt/sources.list.d/kubernetes.list
apt-get update -y
apt-get install -y kubelet=1.29.0-1.1 kubeadm=1.29.0-1.1 kubectl=1.29.0-1.1
apt-mark hold kubelet kubeadm kubectl
systemctl enable kubelet

echo "Waiting for join command from control plane..."
for i in $(seq 1 30); do
  if aws s3 cp s3://${s3_bucket}/cluster/join-command.sh /tmp/join-command.sh 2>/dev/null; then
    echo "Join command retrieved successfully."
    break
  fi
  sleep 20
done

HOSTNAME="uks-docker-worker-$(hostname -s | tail -c 3)"
bash /tmp/join-command.sh --node-name "$HOSTNAME"

echo "Docker worker setup complete."
