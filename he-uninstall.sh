
#!/usr/bin/env bash
#
# HE IPv6 Tunnel Uninstaller
# Compatible with:
#   - Legacy: /usr/local/sbin/he-ipv6-up.sh
#   - New:    /etc/he-ipv6.conf + he-ipv6-manager
#
# Scope:
#   - HE SIT tunnel interface
#   - HE IPv6 addresses
#   - HE dedicated policy routing
#   - HE systemd service and scripts
#
# Does NOT modify:
#   - Native IPv4 / IPv6 default routes
#   - eth0
#   - tun0
#   - 3m-ui / Mihomo / AimiliVPN
#

set -Eeuo pipefail

SERVICE="he-ipv6.service"
IFACE="he-ipv6"
TABLE="200"
PRIORITY="100"

LEGACY_SCRIPT="/usr/local/sbin/he-ipv6-up.sh"
MANAGER="/usr/local/sbin/he-ipv6-manager"
CONFIG="/etc/he-ipv6.conf"
SERVICE_FILE="/etc/systemd/system/he-ipv6.service"

BACKUP_DIR="/root/he-ipv6-backup-$(date +%Y%m%d-%H%M%S)"

log() {
    echo "[HE-UNINSTALL] $*"
}

warn() {
    echo "[WARNING] $*" >&2
}

die() {
    echo "[ERROR] $*" >&2
    exit 1
}

if [[ $EUID -ne 0 ]]; then
    die "请使用 root 权限运行。"
fi

echo
echo "=========================================="
echo "       HE IPv6 Tunnel Uninstaller"
echo "=========================================="
echo
echo "本脚本计划清理："
echo "  - HE SIT 隧道接口: $IFACE"
echo "  - HE 专用策略路由表: $TABLE"
echo "  - HE 策略路由规则: priority $PRIORITY"
echo "  - HE systemd 服务: $SERVICE"
echo "  - HE 管理脚本及配置文件"
echo
echo "不会主动修改："
echo "  - IPv4 默认路由"
echo "  - IPv6 默认路由"
echo "  - eth0"
echo "  - tun0"
echo "  - 3m-ui / Mihomo / AimiliVPN"
echo

read -r -p "确认继续卸载？请输入 YES: " CONFIRM

[[ "$CONFIRM" == "YES" ]] || {
    log "用户取消操作。"
    exit 0
}

# --------------------------------------------------
# 1. Detect configuration
# --------------------------------------------------

log "检查 HE 配置..."

CLIENT6=""
EXIT6=""
PREFIX=""
GATEWAY=""
CONFIG_TABLE="$TABLE"
CONFIG_PRIORITY="$PRIORITY"
CONFIG_IFACE="$IFACE"

if [[ -f "$CONFIG" ]]; then
    # Load only expected shell assignments.
    # Configuration must be a trusted root-owned file.
    if [[ "$(stat -c '%U' "$CONFIG")" != "root" ]]; then
        die "$CONFIG 不属于 root，拒绝加载。"
    fi

    # shellcheck disable=SC1090
    source "$CONFIG"

    CONFIG_IFACE="${IFACE:-$IFACE}"
    CONFIG_TABLE="${TABLE:-$TABLE}"
    CONFIG_PRIORITY="${PRIORITY:-$PRIORITY}"

    log "检测到新版配置。"
fi

# Legacy fallback values
CLIENT6="${CLIENT6:-2001:470:18:292::2/64}"
EXIT6="${EXIT6:-2001:470:19:291::10}"
PREFIX="${PREFIX:-2001:470:19:291::/64}"
GATEWAY="${GATEWAY:-2001:470:18:292::1}"

# Validate identifiers before using them.
[[ "$CONFIG_IFACE" =~ ^[a-zA-Z0-9_.-]+$ ]] ||
    die "非法接口名称。"

[[ "$CONFIG_TABLE" =~ ^[0-9]+$ ]] ||
    die "非法路由表编号。"

[[ "$CONFIG_PRIORITY" =~ ^[0-9]+$ ]] ||
    die "非法策略规则优先级。"

# --------------------------------------------------
# 2. Backup
# --------------------------------------------------

log "创建备份目录：$BACKUP_DIR"

mkdir -m 700 -p "$BACKUP_DIR"

for file in \
    "$CONFIG" \
    "$LEGACY_SCRIPT" \
    "$MANAGER" \
    "$SERVICE_FILE"
do
    if [[ -f "$file" ]]; then
        cp -a "$file" "$BACKUP_DIR/"
        log "已备份：$file"
    fi
done

# Save current network state for reference.
ip -d tunnel show > "$BACKUP_DIR/tunnels.txt" 2>&1 || true
ip -6 addr show > "$BACKUP_DIR/ipv6-addresses.txt" 2>&1 || true
ip -6 route show table all > "$BACKUP_DIR/ipv6-routes.txt" 2>&1 || true
ip -6 rule show > "$BACKUP_DIR/ipv6-rules.txt" 2>&1 || true
ip -6 route show default > "$BACKUP_DIR/ipv6-default-route.txt" 2>&1 || true

# --------------------------------------------------
# 3. Stop and disable systemd service
# --------------------------------------------------

log "停止 HE systemd 服务..."

systemctl stop "$SERVICE" 2>/dev/null || true
systemctl disable "$SERVICE" 2>/dev/null || true

# --------------------------------------------------
# 4. Remove HE policy routing rule
# --------------------------------------------------

log "清理 HE 策略路由规则..."

while ip -6 rule del priority "$CONFIG_PRIORITY" \
    from "$EXIT6/128" table "$CONFIG_TABLE" 2>/dev/null
do
    :
done

# --------------------------------------------------
# 5. Remove HE-specific routes
# --------------------------------------------------

log "清理 HE 专用路由..."

ip -6 route del "$PREFIX" dev "$CONFIG_IFACE" \
    table "$CONFIG_TABLE" 2>/dev/null || true

ip -6 route del default via "$GATEWAY" dev "$CONFIG_IFACE" \
    table "$CONFIG_TABLE" 2>/dev/null || true

# Do not flush the whole routing table.
# Other routes in this table may belong to other services.

# --------------------------------------------------
# 6. Remove HE IPv6 addresses
# --------------------------------------------------

log "清理 HE IPv6 地址..."

if [[ -n "$EXIT6" ]]; then
    ip -6 addr del "$EXIT6/128" dev lo 2>/dev/null || true
fi

if [[ -n "$CLIENT6" ]] && ip link show "$CONFIG_IFACE" >/dev/null 2>&1; then
    ip -6 addr del "$CLIENT6" dev "$CONFIG_IFACE" 2>/dev/null || true
fi

# --------------------------------------------------
# 7. Remove HE tunnel interface
# --------------------------------------------------

log "删除 HE SIT 隧道接口..."

if ip link show "$CONFIG_IFACE" >/dev/null 2>&1; then
    ip tunnel del "$CONFIG_IFACE" 2>/dev/null || \
        ip link del "$CONFIG_IFACE" 2>/dev/null || true
fi

# --------------------------------------------------
# 8. Remove persistent files
# --------------------------------------------------

log "删除 HE 持久化配置..."

rm -f "$SERVICE_FILE"
rm -f "$LEGACY_SCRIPT"
rm -f "$MANAGER"
rm -f "$CONFIG"

systemctl daemon-reload
systemctl reset-failed "$SERVICE" 2>/dev/null || true

# --------------------------------------------------
# 9. Verification
# --------------------------------------------------

log "执行卸载验证..."

echo
echo "===== HE TUNNEL ====="
ip -d tunnel show "$CONFIG_IFACE" 2>/dev/null || \
    echo "HE tunnel interface not found."

echo
echo "===== HE EXIT ADDRESS ====="
ip -6 addr show dev lo | grep -F "$EXIT6" || \
    echo "HE exit address not found."

echo
echo "===== HE POLICY RULE ====="
ip -6 rule show | grep -E "priority $CONFIG_PRIORITY:" || \
    echo "No rule found at configured priority."

echo
echo "===== SYSTEMD SERVICE ====="
systemctl status "$SERVICE" --no-pager 2>&1 || true

echo
echo "===== NATIVE IPV6 DEFAULT ROUTE ====="
ip -6 route show default

echo
echo "===== TUN0 STATUS ====="
ip link show tun0 2>/dev/null || echo "tun0 not found."

echo
echo "===== BACKUP ====="
echo "$BACKUP_DIR"

echo
log "卸载流程执行完毕。"
log "请检查上面的验证结果。"
log "本脚本不会卸载 SIT 内核模块。"
