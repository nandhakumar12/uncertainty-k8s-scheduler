#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/uks-wasm-setup.log | logger -t uks-wasm) 2>&1

echo "Starting WASM worker setup..."

apt-get update -y
apt-get install -y apt-transport-https ca-certificates curl gnupg \
    lsb-release awscli jq python3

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

curl -sSf https://raw.githubusercontent.com/WasmEdge/WasmEdge/master/utils/install.sh | \
    bash -s -- --version 0.13.5

source /root/.wasmedge/env
ln -sf /root/.wasmedge/bin/wasmedge /usr/local/bin/wasmedge
ldconfig

RUNWASI_VERSION="v0.4.0"
curl -LO "https://github.com/containerd/runwasi/releases/download/$${RUNWASI_VERSION}/containerd-shim-wasmedge-linux-x86_64.tar.gz"
tar -C /usr/local/bin -xzf containerd-shim-wasmedge-linux-x86_64.tar.gz
chmod +x /usr/local/bin/containerd-shim-wasmedge-v1
rm containerd-shim-wasmedge-linux-x86_64.tar.gz

mkdir -p /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml

cat <<'WASM_CONF' >> /etc/containerd/config.toml
[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.wasmedge]
  runtime_type = "io.containerd.wasmedge.v1"
  [plugins."io.containerd.grpc.v1.cri".containerd.runtimes.wasmedge.options]
    BinaryName = "/usr/local/bin/containerd-shim-wasmedge-v1"
WASM_CONF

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
    echo "Join command retrieved."
    break
  fi
  sleep 20
done

bash /tmp/join-command.sh --node-name "uks-wasm-worker-01"

echo "WASM worker setup complete."
