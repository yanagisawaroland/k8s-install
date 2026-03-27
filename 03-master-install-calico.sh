#!/bin/bash
# =============================================================
# Calico v3.25.0 离线安装脚本 - Master 节点
# 镜像来源: 10.20.50.225 离线 tar 包导入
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
SRC_CALICO_YAML="/www/new-vm-pull/calico.yaml"
SRC_IMAGES_DIR="/www/new-vm-pull/images"

LOCAL_DIR="/www/k8s"
LOCAL_CALICO_YAML="${LOCAL_DIR}/calico.yaml"
LOCAL_IMAGES_DIR="${LOCAL_DIR}/images"

POD_CIDR="10.244.0.0/16"

IMAGE_TARS=(
    "calico-cni-v3.25.0.tar"
    "calico-kube-controllers-v3.25.0.tar"
    "calico-node-v3.25.0.tar"
)

# -------------------- Step 1: 环境检查 --------------------
log_section "Step 1: 环境检查"

if ! command -v sshpass &>/dev/null; then
    log_info "安装 sshpass ..."
    apt-get install -y sshpass -qq 2>/dev/null || \
    yum install -y sshpass -q 2>/dev/null || \
    { log_error "sshpass 安装失败，请手动安装"; exit 1; }
fi
log_info "✓ sshpass 就绪"

SCP="sshpass -p ${SRC_PASS} scp -o StrictHostKeyChecking=no"

# -------------------- Step 2: 拷贝 calico.yaml --------------------
log_section "Step 2: 从 ${SRC_HOST} 拷贝 calico.yaml"

mkdir -p "${LOCAL_DIR}" "${LOCAL_IMAGES_DIR}"

log_info "拷贝 calico.yaml -> ${LOCAL_DIR}/"
${SCP} ${SRC_USER}@${SRC_HOST}:${SRC_CALICO_YAML} ${LOCAL_DIR}/
log_info "✓ calico.yaml 拷贝完成"

countdown 30 "等待文件稳定"

# -------------------- Step 3: 拷贝离线镜像 --------------------
log_section "Step 3: 从 ${SRC_HOST} 拷贝离线镜像"

log_warn "镜像共约 200MB，拷贝需要一点时间..."
${SCP} -r ${SRC_USER}@${SRC_HOST}:${SRC_IMAGES_DIR}/* ${LOCAL_IMAGES_DIR}/
log_info "✓ 镜像拷贝完成"

log_info "本地镜像文件:"
du -h ${LOCAL_IMAGES_DIR}/* | while read -r line; do
    echo -e "    ${GREEN}${line}${NC}"
done

countdown 30 "等待文件稳定"

# -------------------- Step 4: 导入离线镜像 --------------------
log_section "Step 4: 导入离线镜像到 containerd"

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

log_info "已导入的 calico 镜像:"
ctr -n k8s.io image ls | grep calico | while read -r line; do
    echo -e "    ${GREEN}${line}${NC}"
done

# -------------------- Step 5: 配置 Pod CIDR --------------------
log_section "Step 5: 配置 CALICO_IPV4POOL_CIDR = ${POD_CIDR}"

# 备份
BACKUP="${LOCAL_CALICO_YAML}.bak.$(date +%Y%m%d%H%M%S)"
cp "${LOCAL_CALICO_YAML}" "${BACKUP}"
log_info "已备份: ${BACKUP}"

if ! grep -q "CALICO_IPV4POOL_CIDR" "${LOCAL_CALICO_YAML}"; then
    log_warn "未找到 CALICO_IPV4POOL_CIDR，跳过"
else
    awk -v cidr="${POD_CIDR}" '
    {
        if ($0 ~ /^[[:space:]]*#[[:space:]]*-[[:space:]]*name:[[:space:]]*CALICO_IPV4POOL_CIDR/) {
            match($0, /^([[:space:]]*)/, arr)
            print arr[1] "- name: CALICO_IPV4POOL_CIDR"
            found = 1; next
        }
        if (found == 1 && $0 ~ /^[[:space:]]*#[[:space:]]*value:/) {
            match($0, /^([[:space:]]*)/, arr)
            print arr[1] "  value: \"" cidr "\""
            found = 0; next
        }
        if (found == 1 && $0 ~ /^[[:space:]]*value:/) {
            match($0, /^([[:space:]]*)/, arr)
            print arr[1] "value: \"" cidr "\""
            found = 0; next
        }
        if (found == 1 && $0 !~ /^[[:space:]]*$/) { found = 0 }
        print
    }
    ' "${LOCAL_CALICO_YAML}" > "${LOCAL_CALICO_YAML}.tmp" \
    && mv "${LOCAL_CALICO_YAML}.tmp" "${LOCAL_CALICO_YAML}"

    log_info "CIDR 配置结果:"
    grep -A1 "CALICO_IPV4POOL_CIDR" "${LOCAL_CALICO_YAML}" | while read -r line; do
        echo -e "    ${GREEN}${line}${NC}"
    done
fi

# -------------------- Step 6: 验证镜像与 yaml 地址一致 --------------------
log_section "Step 6: 验证镜像地址"

log_info "calico.yaml 中的镜像地址:"
grep -E "image:" "${LOCAL_CALICO_YAML}" | sort -u | while read -r line; do
    echo -e "    ${GREEN}${line}${NC}"
done

log_info "containerd 中的 calico 镜像:"
ctr -n k8s.io image ls | grep calico | awk '{print $1}' | while read -r line; do
    echo -e "    ${GREEN}${line}${NC}"
done

# -------------------- Step 7: 验证 YAML 格式 --------------------
log_section "Step 7: 验证 calico.yaml 格式"

python3 -c "
import sys
try:
    import yaml
    docs = list(yaml.safe_load_all(open('${LOCAL_CALICO_YAML}')))
    print(f'共 {len(docs)} 个文档块')
except ImportError:
    print('跳过：python3-yaml 未安装')
except Exception as e:
    print(f'YAML 格式错误: {e}')
    sys.exit(1)
" && log_info "✓ YAML 格式验证通过" || { log_error "YAML 格式有误，请检查"; exit 1; }

# -------------------- Step 8: kubectl apply --------------------
log_section "Step 8: kubectl apply 安装 Calico"

log_info "执行: kubectl apply -f ${LOCAL_CALICO_YAML}"
if kubectl apply -f "${LOCAL_CALICO_YAML}"; then
    log_info "✓ Calico 配置已提交到集群"
else
    log_error "kubectl apply 失败，可用 dry-run 排查："
    log_error "  kubectl apply -f ${LOCAL_CALICO_YAML} --dry-run=client"
    exit 1
fi

# -------------------- Step 9: 等待就绪 --------------------
log_section "Step 9: 等待 Calico Pod 就绪"

log_info "等待 calico-node DaemonSet（最长 5 分钟）..."
kubectl rollout status daemonset/calico-node -n kube-system --timeout=300s || \
    log_warn "超时，请手动检查: kubectl get pods -n kube-system | grep calico"

log_info "等待 calico-kube-controllers Deployment..."
kubectl rollout status deployment/calico-kube-controllers -n kube-system --timeout=300s || \
    log_warn "超时，请手动检查: kubectl get pods -n kube-system | grep calico"

# -------------------- 完成 --------------------
log_section "Master 节点安装完成"
echo ""
log_info "Calico v3.25.0 离线安装完成！"
echo -e "  ${YELLOW}查看 Pod:${NC}   kubectl get pods -n kube-system | grep calico"
echo -e "  ${YELLOW}查看节点:${NC}  kubectl get nodes"
echo ""
