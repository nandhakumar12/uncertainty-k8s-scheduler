#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/uks-cluster-b-cp.log | logger -t uks-cluster-b-cp) 2>&1

apt-get update -y
apt-get install -y apt-transport-https ca-certificates curl gnupg lsb-release git python3 python3-pip awscli jq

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

PUBLIC_IP=$(curl -s http://169.254.169.254/latest/meta-data/public-ipv4)
PRIVATE_IP=$(curl -s http://169.254.169.254/latest/meta-data/local-ipv4)

kubeadm init \
  --apiserver-advertise-address="$PRIVATE_IP" \
  --apiserver-cert-extra-sans="$PUBLIC_IP" \
  --pod-network-cidr=10.245.0.0/16 \
  --node-name="uks-cluster-b-cp" \
  --ignore-preflight-errors=NumCPU,Mem \
  2>&1 | tee /var/log/kubeadm-cluster-b-init.log

mkdir -p /home/ubuntu/.kube
cp /etc/kubernetes/admin.conf /home/ubuntu/.kube/config
chown ubuntu:ubuntu /home/ubuntu/.kube/config

export KUBECONFIG=/etc/kubernetes/admin.conf
curl -sL https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml | \
  sed 's|10.244.0.0/16|10.245.0.0/16|g' | kubectl apply -f -

JOIN_CMD=$(kubeadm token create --print-join-command)
echo "$JOIN_CMD --node-name uks-cluster-b-wasm-01" > /tmp/join-command-b.sh
aws s3 cp /tmp/join-command-b.sh s3://${s3_bucket}/cluster-b/join-command.sh
sed "s|$PRIVATE_IP|$PUBLIC_IP|g" /etc/kubernetes/admin.conf > /tmp/cluster-b-kubeconfig.yaml
aws s3 cp /tmp/cluster-b-kubeconfig.yaml s3://${s3_bucket}/cluster-b/kubeconfig.yaml
