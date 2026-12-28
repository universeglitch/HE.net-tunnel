# HE IPv6 Tunnel 自动部署工具使用说明

## 1. 项目介绍

本工具用于在 Debian 12/13 VPS 上自动部署 Hurricane Electric（HE）IPv6 6in4 隧道。

提供两个脚本：

| 脚本 | 用途 |
|---|---|
| `he-install.sh` | 首次部署 HE IPv6 隧道 |
| `he-change.sh` | 更换已有 HE 隧道的参数 |

脚本采用交互式输入。运行后按照提示逐项输入参数，无需手动修改脚本代码。

### 自动完成的工作

- 加载 Linux SIT 隧道模块。
- 创建 HE 虚拟网卡。
- 配置 Client IPv6。
- 配置 Routed `/64`。
- 添加独立 IPv6 出口地址。
- 创建 IPv6 策略路由表。
- 创建源地址策略规则。
- 创建 systemd 服务。
- 设置开机自动启动。
- 测试 IPv6 出口连通性。

## 2. 系统要求

- Debian 12 或 Debian 13。
- Linux 内核支持 SIT 隧道。
- VPS 拥有固定公网 IPv4。
- 已经在 HE Tunnel Broker 创建隧道。
- 已获得 HE Client IPv6 和 Routed `/64`。
- 使用 root 用户运行。

依赖命令：

- `ip`
- `python3`
- `systemctl`
- `curl`

## 3. HE 参数说明

运行脚本时，需要依次输入以下六项参数。

| 参数 | 说明 | 示例 |
|---|---|---|
| HE Server IPv4 | HE 隧道服务器 IPv4 | `216.218.221.6` |
| VPS 本机公网 IPv4 | VPS 的公网 IPv4 | `43.248.10.110` |
| Client IPv6 | HE 分配的隧道客户端 IPv6 | `2001:470:18:292::2/64` |
| HE Gateway IPv6 | HE 隧道网关 IPv6 | `2001:470:18:292::1` |
| Routed IPv6 Prefix | HE 分配的路由网段 | `2001:470:19:291::/64` |
| 独立出口 IPv6 | 从 Routed `/64` 中选择的地址 | `2001:470:19:291::10` |

**注意：以上仅为参数示例。更换 HE 隧道后，必须使用新隧道详情页中的实际参数。不要继续使用旧隧道的 IPv6 地址。**

## 4. 首次安装

### 4.1 创建脚本

将 `he-install.sh` 上传到 VPS。

例如放在 `/root/he-ipv6/` 目录：

```bash
mkdir -p /root/he-ipv6
cd /root/he-ipv6
```

### 4.2 设置执行权限

```bash
chmod +x he-install.sh
```

### 4.3 执行安装

```bash
bash he-install.sh
```

脚本会依次提示输入：

1. HE Server IPv4
2. VPS 本机公网 IPv4
3. Client IPv6
4. HE Gateway IPv6
5. Routed IPv6 Prefix
6. 独立出口 IPv6

输入完成后，脚本显示参数摘要。

确认无误后输入：

```text
yes
```

脚本开始部署。

### 4.4 检查安装结果

```bash
systemctl status he-ipv6.service --no-pager
```

查看隧道：

```bash
ip -d tunnel show he-ipv6
```

查看 IPv6 地址：

```bash
ip -6 addr show
```

查看策略规则：

```bash
ip -6 rule show
```

查看路由表：

```bash
ip -6 route show table 200
```

## 5. 更换 HE 隧道

如果需要更换 HE 节点，使用 `he-change.sh`。

### 5.1 上传脚本

确保以下文件已经存在：

```text
/etc/he-ipv6.conf
/usr/local/sbin/he-ipv6-manager
/etc/systemd/system/he-ipv6.service
```

### 5.2 执行更换

```bash
chmod +x he-change.sh
bash he-change.sh
```

脚本会逐项询问新的 HE 参数。

确认参数后输入：

```text
yes
```

脚本将尝试：

1. 备份当前参数文件。
2. 停止旧 HE 服务。
3. 清理旧隧道配置。
4. 写入新参数。
5. 启动新隧道。
6. 测试新 IPv6 出口。
7. 如果出口测试失败，尝试恢复旧参数。

**注意：更换隧道会造成 HE IPv6 出口短暂中断。建议在维护时间执行。**

## 6. 默认配置

脚本使用以下固定参数：

| 配置项目 | 默认值 |
|---|---|
| 虚拟网卡名称 | `he-ipv6` |
| MTU | `1480` |
| IPv6 策略路由表 | `200` |
| 策略规则优先级 | `100` |
| 独立出口地址示例 | Routed `/64` 中的 `::10` |
| systemd 服务 | `he-ipv6.service` |
| 参数文件 | `/etc/he-ipv6.conf` |
| 管理程序 | `/usr/local/sbin/he-ipv6-manager` |

## 7. 验证 IPv6 出口

假设独立出口地址为：

```text
2001:470:19:291::10
```

执行：

```bash
curl -6 -sS \
  --interface 2001:470:19:291::10 \
  https://api64.ipify.org
```

预期返回：

```text
2001:470:19:291::10
```

也可以使用：

```bash
curl -6 -sS \
  --interface 2001:470:19:291::10 \
  https://ifconfig.co/ip
```

## 8. 日常管理

### 查看服务状态

```bash
systemctl status he-ipv6.service
```

### 查看服务日志

```bash
journalctl -u he-ipv6.service -n 50 --no-pager
```

### 启动服务

```bash
systemctl start he-ipv6.service
```

### 停止服务

```bash
systemctl stop he-ipv6.service
```

### 重启服务

```bash
systemctl restart he-ipv6.service
```

### 设置开机启动

```bash
systemctl enable he-ipv6.service
```

### 取消开机启动

```bash
systemctl disable he-ipv6.service
```

## 9. 网络隔离原则

本工具采用独立 IPv6 策略路由，不修改系统默认路由。

设计原则：

- 不修改 VPS 原有 IPv4 默认路由。
- 不修改 VPS 原有 IPv6 默认路由。
- 不修改 `eth0`。
- 不修改其他 VPN 隧道，例如 `tun0`。
- 不开启 IPv6 forwarding。
- 仅指定独立 IPv6 源地址的流量使用 HE 隧道。

这样可以让 HE IPv6 出口与 VPS 原有网络并行工作。

## 10. 重要注意事项

1. 更换 HE 隧道时，必须重新获取全部新参数。
2. Routed `/64` 必须属于当前 HE 隧道。
3. 独立出口 IPv6 必须属于当前 Routed `/64`。
4. 不要将旧隧道的 Routed `/64` 用于新隧道。
5. 不要随意修改策略路由表编号和优先级。
6. 首次部署前建议备份现有网络配置。
7. 更换隧道前建议保留旧参数备份。
8. 首次安装脚本适用于尚未部署该工具的机器；已有旧版 HE 配置的机器，应先迁移配置，避免旧规则残留。
9. 当前脚本属于基础版本，执行前应先审查并在测试环境验证，特别是更换失败后的回滚行为。
10. 在确认重启恢复正常之前，不要将该工具用于生产环境的唯一 IPv6 出口。

---

**项目目标：** 通过交互式脚本快速部署和更换 HE IPv6 隧道，并为 VPS 提供可独立选择的公网 IPv6 出口。
