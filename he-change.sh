#!/bin/bash
set -Eeuo pipefail

CONFIG="/etc/he-ipv6.conf"
MANAGER="/usr/local/sbin/he-ipv6-manager"

[[ $EUID -eq 0 ]] || { echo "请使用 root 运行"; exit 1; }

[[ -f "$CONFIG" && -x "$MANAGER" ]] || {
    echo "尚未安装 HE 管理程序，请先运行 he-install.sh"
    exit 1
}

for cmd in ip python3 systemctl curl; do
    command -v "$cmd" >/dev/null || exit 1
done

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
            raise ValueError("必须使用 /64")
        print(x)
    elif kind == "prefix":
        x = ipaddress.IPv6Network(v, strict=True)
        if x.prefixlen != 64:
            raise ValueError("必须是 /64")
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

echo "========== HE 隧道参数更换 =========="

ask "新 HE Server IPv4" ipv4
SERVER="$REPLY"

ask "VPS 本机公网 IPv4" ipv4
LOCAL="$REPLY"

ask "新 Client IPv6" interface
CLIENT6="$REPLY"

ask "新 HE Gateway IPv6" ipv6
GATEWAY="$REPLY"

ask "新 Routed IPv6 Prefix" prefix
PREFIX="$REPLY"

while true; do
    read -rp "新独立出口 IPv6: " EXIT6
    if EXIT6=$(validate "$EXIT6" ipv6 2>/dev/null) &&
       python3 - "$PREFIX" "$EXIT6" <<'PY'
import sys, ipaddress
n = ipaddress.IPv6Network(sys.argv[1])
a = ipaddress.IPv6Address(sys.argv[2])
sys.exit(0 if a in n and a != n.network_address else 1)
PY
    then
        break
    fi
    echo "出口地址不属于新 Routed /64，请重新输入。"
done

python3 - "$CLIENT6" "$GATEWAY" <<'PY'
import sys, ipaddress
a = ipaddress.IPv6Interface(sys.argv[1])
b = ipaddress.IPv6Address(sys.argv[2])
if b not in a.network:
    sys.exit("错误：Gateway 不属于 Client IPv6 所在的 /64")
PY

ip -o -4 addr show | awk '{print $4}' |
    cut -d/ -f1 | grep -Fxq "$LOCAL" || {
    echo "本机没有配置 IPv4 $LOCAL"
    exit 1
}

echo
echo "========== 新参数确认 =========="
echo "HE Server : $SERVER"
echo "本机 IPv4 : $LOCAL"
echo "Client IPv6: $CLIENT6"
echo "Gateway   : $GATEWAY"
echo "Routed /64: $PREFIX"
echo "出口 IPv6 : $EXIT6"
echo "================================"

read -rp "确认更换？输入 yes 继续: " CONFIRM
[[ "$CONFIRM" == "yes" ]] || exit 0

BACKUP="/root/he-ipv6-config-$(date +%Y%m%d-%H%M%S).bak"
cp -a "$CONFIG" "$BACKUP"

# 先停止旧隧道，清理旧地址和路由
systemctl stop he-ipv6.service

write_config() {
    cat > "$CONFIG" <<EOF
SERVER='$1'
LOCAL='$2'
CLIENT6='$3'
GATEWAY='$4'
PREFIX='$5'
EXIT6='$6'
IFACE='he-ipv6'
MTU='1480'
TABLE='200'
PRIORITY='100'
EOF
    chmod 600 "$CONFIG"
}

write_config "$SERVER" "$LOCAL" "$CLIENT6" \
    "$GATEWAY" "$PREFIX" "$EXIT6"

systemctl start he-ipv6.service

echo
echo "========== 测试新出口 =========="

RESULT=$(curl -6 -sS \
    --interface "$EXIT6" \
    --connect-timeout 10 \
    --max-time 20 \
    https://api64.ipify.org 2>&1) || RESULT="FAILED"

if [[ "$RESULT" == "$EXIT6" ]]; then
    echo "新隧道测试成功！"
    echo "出口 IPv6：$RESULT"
    echo "旧参数备份：$BACKUP"
    exit 0
fi

echo "新隧道测试失败：$RESULT"
echo "正在恢复旧配置……"

systemctl stop he-ipv6.service || true
cp -a "$BACKUP" "$CONFIG"
systemctl start he-ipv6.service || true

echo "已尝试恢复旧配置。"
echo "请检查：systemctl status he-ipv6.service"
exit 1
