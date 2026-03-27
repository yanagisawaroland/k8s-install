#!/bin/bash
# setup-ssh-keys.sh
# 在集群任意节点执行一次，完成所有节点 root 免密互信
# 用法: bash /root/setup-ssh-keys.sh
set -e
LOG=/www/shell/setup-ssh-keys.log
exec > >(tee -a "$LOG") 2>&1

# ---- 从 /etc/hosts 自动读取集群节点（排除 localhost/注释行）----
# 格式示例（hosts 里的集群行）: 10.20.50.71  master71
NODES=()
while IFS= read -r line; do
  [[ "$line" =~ ^#   ]] && continue
  [[ "$line" =~ ^127 ]] && continue
  [[ "$line" =~ ^::1 ]] && continue
  [[ -z "$line"       ]] && continue
  ip=$(echo "$line" | awk '{print $1}')
  NODES+=("$ip")
done < /etc/hosts

if [ ${#NODES[@]} -eq 0 ]; then
  echo "[ERROR] /etc/hosts 中未找到集群节点，请检查 hosts 配置"
  exit 1
fi

echo "=========================================="
echo " SSH 免密配置开始: $(date)"
echo " 节点列表: ${NODES[*]}"
echo "=========================================="

ROOT_PASS="remanco"

# ---- 1. 生成本机 SSH 密钥（如已存在则跳过）----
echo "[1/3] 检查/生成 SSH 密钥对 ..."
if [ ! -f /root/.ssh/id_rsa ]; then
  ssh-keygen -t rsa -b 4096 -N '' -f /root/.ssh/id_rsa -C "root@$(hostname)"
  echo "  已生成: /root/.ssh/id_rsa"
else
  echo "  已存在: /root/.ssh/id_rsa，跳过生成"
fi
chmod 700 /root/.ssh

# ---- 2. 向所有节点（含自身）分发公钥 ----
echo "[2/3] 分发公钥到所有节点 ..."
for ip in "${NODES[@]}"; do
  echo -n "  -> $ip ... "
  sshpass -p "$ROOT_PASS" ssh-copy-id \
    -o StrictHostKeyChecking=no \
    -o ConnectTimeout=10 \
    -i /root/.ssh/id_rsa.pub \
    root@"$ip" 2>/dev/null \
    && echo "OK" || echo "FAILED（跳过，可手动检查）"
done

# ---- 3. 从所有节点收集公钥，合并到本机 authorized_keys，再推回去 ----
echo "[3/3] 收集所有节点公钥并互相授权 ..."
TMP_KEYS=$(mktemp)
for ip in "${NODES[@]}"; do
  echo -n "  收集 $ip 公钥 ... "
  sshpass -p "$ROOT_PASS" ssh \
    -o StrictHostKeyChecking=no \
    -o ConnectTimeout=10 \
    root@"$ip" \
    "cat /root/.ssh/id_rsa.pub 2>/dev/null || true" >> "$TMP_KEYS" 2>/dev/null \
    && echo "OK" || echo "FAILED（跳过）"
done

# 去重合并
sort -u "$TMP_KEYS" >> /root/.ssh/authorized_keys
sort -u /root/.ssh/authorized_keys -o /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
echo "  本机 authorized_keys 已更新（$(wc -l < /root/.ssh/authorized_keys) 条）"

# 将合并后的 authorized_keys 推送到所有节点
echo "  推送 authorized_keys 到所有节点 ..."
for ip in "${NODES[@]}"; do
  echo -n "  -> $ip ... "
  sshpass -p "$ROOT_PASS" scp \
    -o StrictHostKeyChecking=no \
    -o ConnectTimeout=10 \
    /root/.ssh/authorized_keys \
    root@"$ip":/root/.ssh/authorized_keys 2>/dev/null \
    && echo "OK" || echo "FAILED（跳过）"
done

rm -f "$TMP_KEYS"

# ---- 验证 ----
echo ""
echo "=========================================="
echo " 验证免密登录 ..."
echo "=========================================="
ALL_OK=true
for ip in "${NODES[@]}"; do
  RESULT=$(ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5 \
    -o BatchMode=yes root@"$ip" "hostname" 2>/dev/null || echo "FAIL")
  if [ "$RESULT" = "FAIL" ]; then
    echo "  ✗ $ip -> 免密登录失败，请手动检查"
    ALL_OK=false
  else
    echo "  ✓ $ip -> $RESULT"
  fi
done

echo ""
echo "=========================================="
echo " 完成: $(date)   日志: $LOG"
if $ALL_OK; then
  echo " 所有节点免密登录配置成功"
else
  echo " 部分节点失败，请查看日志排查"
fi
echo "=========================================="
