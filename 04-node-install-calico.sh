#!/bin/bash
# =============================================================
# Calico v3.25.0 离线镜像导入脚本 - Node 节点
# 从 10.20.50.225 拷贝镜像并导入 containerd
# =============================================================

set -e

# -------------------- 颜色输出 --------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()    { echo -e "${GREEN}[INFO]${NC}  $1"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC}  $1"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $1"; }
log_section() { echo -e "\n${BLUE}========== $1 ==========${NC}"; }

countdown() {
    local seconds=$1
    local msg=$2
    echo -ne "${YELLOW}[WAIT]${NC}  ${msg}: "
    for ((i=seconds; i>0; i--)); do
        echo -ne "${i}s "
        sleep 1
    done
    echo -e "✓"
}

# -------------------- 变量配置 --------------------
SRC_HOST="10.20.50.225"
SRC_USER="root"
SRC_PASS="remanco"
SRC_IMAGES_DIR="/www/new-vm-pull/images"

LOCAL_IMAGES_DIR="/www/k8s/images"

IMAGE_TARS=(
    "calico-cni-v3.25.0.tar"
    "calico-kube-controllers-v3.25.0.tar"
    "calico-node-v3.25.0.tar"
)

# -------------------- Step 1: 环境检查 --------------------
log_section "Step 1: 环境检查"

NODE_IP=$(hostname -I | awk '{print $1}')
log_info "当前节点: $(hostname)  IP: ${NODE_IP}"

if ! command -v sshpass &>/dev/null; then
    log_info "安装 sshpass ..."
    apt-get install -y sshpass -qq 2>/dev/null || \
    yum install -y sshpass -q 2>/dev/null || \
    { log_error "sshpass 安装失败，请手动安装"; exit 1; }
fi
log_info "✓ sshpass 就绪"

SCP="sshpass -p ${SRC_PASS} scp -o StrictHostKeyChecking=no"

# -------------------- Step 2: 拷贝离线镜像 --------------------
log_section "Step 2: 从 ${SRC_HOST} 拷贝离线镜像"

mkdir -p "${LOCAL_IMAGES_DIR}"

log_warn "镜像共约 200MB，拷贝需要一点时间..."
${SCP} -r ${SRC_USER}@${SRC_HOST}:${SRC_IMAGES_DIR}/* ${LOCAL_IMAGES_DIR}/
log_info "✓ 镜像拷贝完成"

log_info "本地镜像文件:"
du -h ${LOCAL_IMAGES_DIR}/* | while read -r line; do
    echo -e "    ${GREEN}${line}${NC}"
done

# 等待 30 秒
countdown 30 "等待文件稳定"

# -------------------- Step 3: 导入镜像 --------------------
log_section "Step 3: 导入离线镜像到 containerd"

for tar in "${IMAGE_TARS[@]}"; do
    TAR_PATH="${LOCAL_IMAGES_DIR}/${tar}"
    if [ ! -f "${TAR_PATH}" ]; then
        log_error "镜像文件不存在: ${TAR_PATH}"
        exit 1
    fi
    log_info "导入: ${tar} ..."
    ctr -n k8s.io image import "${TAR_PATH}"
    log_info "✓ ${tar} 导入成功"
done

# -------------------- Step 4: 验证 --------------------
log_section "Step 4: 验证镜像导入结果"

log_info "已导入的 calico 镜像:"
ctr -n k8s.io image ls | grep calico | while read -r line; do
    echo -e "    ${GREEN}${line}${NC}"
done

IMPORTED=$(ctr -n k8s.io image ls | grep -c calico || true)
if [ "${IMPORTED}" -ge 3 ]; then
    log_info "✓ 共导入 ${IMPORTED} 个 calico 镜像，导入完成"
else
    log_warn "仅检测到 ${IMPORTED} 个 calico 镜像，请检查是否导入完整"
fi

# -------------------- 完成 --------------------
log_section "Node 节点镜像导入完成"
echo ""
log_info "节点 ${NODE_IP} calico 镜像已就绪"
echo -e "  ${YELLOW}验证命令:${NC}  ctr -n k8s.io image ls | grep calico"
echo ""
