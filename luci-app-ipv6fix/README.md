# luci-app-ipv6fix

一个运行在 OpenWrt/ImmortalWrt 上的轻量 IPv6 修复应用。

## 功能

- 自动从防火墙 `wan` 区域解析 WAN 网络与设备，不写死 `usb0`。
- 检查 WAN IPv6 接口：
  - 接口 `down` 时执行 `ifup`；
  - IPv6 接口 `up` 但未取得 IPv6 地址时，按冷却时间执行 `ifup`。
- 检查 `odhcpd`：
  - 进程不存在时重启；
  - CPU 占用超过阈值（默认 80%）时重启；
  - relay 模式下 WAN 设备 `proxy_ndp` 不为 1 时重启。
- 支持手动「立即修复」与 procd 守护的自动检查。
- 入口在 LuCI「服务」分类：`服务 -> IPv6 修复`。

## 文件

| 路径 | 作用 |
|---|---|
| `luasrc/controller/ipv6fix.lua` | LuCI 菜单与 status/repair/save 接口 |
| `luasrc/view/ipv6fix/index.htm` | 页面 |
| `root/usr/sbin/ipv6fix` | 修复脚本（核心逻辑） |
| `root/etc/init.d/ipv6fix` | procd 服务，运行 watchdog |
| `root/etc/hotplug.d/iface/90-ipv6fix` | WAN 区域接口 ifup 后触发修复 |
| `root/etc/config/ipv6fix` | UCI 默认配置 |

## 配置

`/etc/config/ipv6fix` 的 `main` 段：

- `enabled`：启用自动修复（默认 `1`）
- `interval`：检查间隔秒数（默认 `60`）
- `cooldown`：同一设备 `proxy_ndp` 修复冷却秒数（默认 `300`）
- `wan_retry`：WAN 接口 `ifup` 冷却秒数（默认 `300`）
- `cpu_threshold`：`odhcpd` CPU 百分比阈值（默认 `80`）
- `wan_zone`： firewall 区域名（默认 `wan`）

## 注意

自动修复会执行 `ifup` 和/或重启 `odhcpd`，会造成 IPv6 短暂中断；IPv4 不受影响。
第一次部署后可在页面关闭「启用自动修复」，只使用手动「立即修复」。
