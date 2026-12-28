#!/bin/bash
set -Eeuo pipefail

CONFIG="/etc/he-ipv6.conf"
MANAGER="/usr/local/sbin/he-ipv6-manager"
SERVICE="/etc/systemd/system/he-ipv6.service"
BACKUP="/root/he-ipv6-backup-$(date +%Y%m%d-%H%M%S)"

[[ $EUID -eq 0 ]] || { echo "请使用 root 运行"; exit 1; }

for cmd in ip python3 systemctl curl; do
    command -v "$cmd" >/dev/null || {
        echo "缺少依赖：$cmd"
        exit 1
    }
done

# IPv4 / IPv6 参数校验及标准化
validate() {
    python3 - "$1" "$2" <<'PY'
import sys, ipaddress
v, kind = sys.argv[1], sys.argv[2]
try:
    if kind == "ipv4":
        print(ipaddress.IPv4Address(v))
    elif kind == "ipv6":
        print(ipaddress.IPv6Address(v))
    elif kind == "interface":
        x = ipaddress.IPv6Interface(v)
        if x.network.prefixlen != 64:
            raise ValueError("Client IPv6 必须使用 /64")
        print(x)
    elif kind == "prefix":
        x = ipaddress.IPv6Network(v, strict=True)
        if x.prefixlen != 64:
            raise ValueError("Routed Prefix 必须是 /64")
        print(x)
except Exception as e:
    print("参数错误：" + str(e), file=sys.stderr)
    sys.exit(1)
PY
}

ask() {
    local label="$1" kind="$2" value result
    while true; do
        read -rp "$label: " value
        if result=$(validate "$value" "$kind" 2>/dev/null); then
            REPLY="$result"
            return
        fi
        echo "输入无效，请重新输入。"
    done
}

echo "========== HE IPv6 首次安装 =========="

ask "HE Server IPv4" ipv4
SERVER="$REPLY"

ask "VPS 本机公网 IPv4" ipv4
LOCAL="$REPLY"

ask "Client IPv6（例如 2001:470:18:292::2/64）" interface
CLIENT6="$REPLY"

ask "HE Gateway IPv6" ipv6
GATEWAY="$REPLY"

ask "Routed IPv6 Prefix（必须 /64）" prefix
PREFIX="$REPLY"

while true; do
    read -rp "独立出口 IPv6（例如 ${PREFIX%::/64}::10）: " EXIT6
    if EXIT6=$(validate "$EXIT6" ipv6 2>/dev/null); then
        if python3 - "$PREFIX" "$EXIT6" <<'PY'
import sys, ipaddress
n = ipaddress.IPv6Network(sys.argv[1])
a = ipaddress.IPv6Address(sys.argv[2])
sys.exit(0 if a in n and a != n.network_address else 1)
PY
        then
            break
        fi
    fi
    echo "出口 IPv6 必须属于 Routed /64 网段。"
done

# 确认 Client IPv6 和 Gateway 属于同一隧道网段
python3 - "$CLIENT6" "$GATEWAY" <<'PY'
import sys, ipaddress
a = ipaddress.IPv6Interface(sys.argv[1])
b = ipaddress.IPv6Address(sys.argv[2])
if b not in a.network:
    sys.exit("错误：Gateway 不属于 Client IPv6 所在的 /64")
PY

# 本机 IPv4 必须已经配置在网卡上
ip -o -4 addr show | awk '{print $4}' |
    cut -d/ -f1 | grep -Fxq "$LOCAL" || {
    echo "错误：本机没有配置 IPv4 $LOCAL"
    exit 1
}

echo
echo "========== 参数确认 =========="
echo "HE Server : $SERVER"
echo "本机 IPv4 : $LOCAL"
echo "Client IPv6: $CLIENT6"
echo "Gateway   : $GATEWAY"
echo "Routed /64: $PREFIX"
echo "出口 IPv6 : $EXIT6"
echo "MTU       : 1480"
echo "网卡      : he-ipv6"
echo "路由表    : 200"
echo "================================"

read -rp "确认安装？输入 yes 继续: " CONFIRM
[[ "$CONFIRM" == "yes" ]] || exit 0

mkdir -p "$BACKUP"

# 备份旧文件
for f in "$CONFIG" "$MANAGER" "$SERVICE" \
         /usr/local/sbin/he-ipv6-up.sh; do
    if [[ -f "$f" ]]; then
        cp -a "$f" "$BACKUP/"
    fi
done

echo "备份目录：$BACKUP"

# 写入参数文件
cat > "$CONFIG" <<EOF
SERVER='$SERVER'
LOCAL='$LOCAL'
CLIENT6='$CLIENT6'
GATEWAY='$GATEWAY'
PREFIX='$PREFIX'
EXIT6='$EXIT6'
IFACE='he-ipv6'
MTU='1480'
TABLE='200'
PRIORITY='100'
EOF
chmod 600 "$CONFIG"

# 创建统一管理程序
cat > "$MANAGER" <<'MANAGER_EOF'
#!/bin/bash
set -Eeuo pipefail
source /etc/he-ipv6.conf

down() {
    ip -6 rule del priority "$PRIORITY" \
        from "$EXIT6/128" table "$TABLE" 2>/dev/null || true

    ip -6 route flush table "$TABLE" 2>/dev/null || true

    ip -6 addr del "$EXIT6/128" dev lo 2>/dev/null || true

    if ip link show dev "$IFACE" >/dev/null 2>&1; then
        ip -6 addr del "$CLIENT6" dev "$IFACE" 2>/dev/null || true
        ip tunnel del "$IFACE" 2>/dev/null || true
    fi
}

up() {
    down

    modprobe sit

    ip tunnel add "$IFACE" mode sit \
        remote "$SERVER" local "$LOCAL" ttl 255

    ip link set dev "$IFACE" mtu "$MTU" up

    ip -6 addr add "$CLIENT6" dev "$IFACE"

    ip -6 addr add "$EXIT6/128" dev lo

    ip -6 route replace table "$TABLE" \
        "$PREFIX" dev "$IFACE"

    ip -6 route replace table "$TABLE" \
        default via "$GATEWAY" dev "$IFACE"

    ip -6 rule add priority "$PRIORITY" \
        from "$EXIT6/128" table "$TABLE"

    echo "HE IPv6 隧道配置完成。"
}

case "${1:-}" in
    up) up ;;
    down) down ;;
    *) echo "用法：$0 {up|down}"; exit 1 ;;
esac
MANAGER_EOF

chmod 700 "$MANAGER"

# 创建 systemd 服务
cat > "$SERVICE" <<'SERVICE_EOF'
[Unit]
Description=Hurricane Electric IPv6 Tunnel
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/he-ipv6-manager up
ExecStop=/usr/local/sbin/he-ipv6-manager down
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
SERVICE_EOF

systemctl daemon-reload
systemctl enable he-ipv6.service
systemctl restart he-ipv6.service

echo
echo "========== 安装结果 =========="
systemctl --no-pager --full status he-ipv6.service
ip -6 rule show
ip -6 route show table 200
