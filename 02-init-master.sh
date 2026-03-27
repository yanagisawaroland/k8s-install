#!/bin/bash
# ============================================================
# 02-init-master.sh
# 仅在 master71（10.20.50.71）上执行
# 前提：01-install-k8s.sh 已在所有节点执行完成
# ============================================================
set -e
LOG=/root/02-init-master.log
exec > >(tee -a "$LOG") 2>&1

MASTER_IP="10.20.50.71"
POD_CIDR="10.244.0.0/16"
K8S_VER="v1.27.1"
IMAGE_REPO="registry.aliyuncs.com/google_containers"

echo "=========================================="
echo " Master 初始化开始: $(date)"
echo " Master IP : $MASTER_IP"
echo " Pod CIDR  : $POD_CIDR"
echo " K8s 版本  : $K8S_VER"
echo "=========================================="

# ── 1. 预拉取镜像（可选，网络慢时先拉避免 init 超时）─────
echo "[1/4] 预拉取 K8s 镜像 ..."
kubeadm config images pull \
  --kubernetes-version=${K8S_VER} \
  --image-repository=${IMAGE_REPO} || true

# ── 2. kubeadm init ────────────────────────────────────────
echo "[2/4] kubeadm init ..."
kubeadm init \
  --control-plane-endpoint="${MASTER_IP}:6443" \
  --pod-network-cidr=${POD_CIDR} \
  --kubernetes-version=${K8S_VER} \
  --image-repository=${IMAGE_REPO} \
  --cri-socket=unix:///var/run/containerd/containerd.sock \
  2>&1 | tee /root/kubeadm-init.log

# ── 3. 配置 kubectl ────────────────────────────────────────
echo "[3/4] 配置 kubectl ..."
mkdir -p $HOME/.kube
cp -f /etc/kubernetes/admin.conf $HOME/.kube/config
chown $(id -u):$(id -g) $HOME/.kube/config

# kubectl 补全
echo 'source <(kubectl completion bash)' >> ~/.bashrc
source ~/.bashrc 2>/dev/null || true

echo "当前节点状态:"
kubectl get nodes -o wide

# ── 4. 打印 join 命令（供 worker 节点使用）───────────────
echo ""
echo "=========================================="
echo " Worker 节点加入命令（在 node72/73/74 执行）:"
echo "=========================================="
grep -A2 "kubeadm join" /root/kubeadm-init.log | tail -3
echo ""
echo "=========================================="
echo " 初始化完成: $(date)"
echo " 日志: $LOG  |  kubeadm 日志: /root/kubeadm-init.log"
echo ""
echo " 下一步:"
echo "   1. 在 node72/73/74 执行上面的 kubeadm join 命令"
echo "   2. 在 master71 执行 03-install-calico.sh"
echo "=========================================="

# ── 初始化失败清理参考 ────────────────────────────────────
# kubeadm reset -f
# rm -rf /etc/kubernetes/manifests/*
# rm -rf ~/.kube/
