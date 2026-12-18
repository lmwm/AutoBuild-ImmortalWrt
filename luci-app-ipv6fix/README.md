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
- 入口在 LuCI「服务」分类：`服务 -> IPv6 修复`，两个功能用**顶部标签**区分。
  标签复用 LuCI 标准 `.cbi-tabmenu` 结构（与「网络 → 接口」页一致），不自带标签样式。
- **IPv6 防火墙规则**：在同一页面「IPv6 防火墙」标签下按设备 MAC 添加/删除放行规则：
  - 入站：`wan -> lan`，`family ipv6`，`dest_ip` 自动取该 MAC 的全部当前全球 IPv6 地址；
  - 设备地址变化后可由 monitor 或「全部同步」自动更新。
  - 添加时可用「从设备列表选择」下拉快速选设备，MAC 与名称自动填入。

### 两条规则的作用与重叠说明

只生成一条**入站**规则：

| 规则 | 作用 | fw4 条件 |
|---|---|---|
| IPv6 入站 `<名称>` | 只允许外网访问这一台下游设备（NAS、远程桌面、摄像头等） | `src=wan` `dest=lan` `family=ipv6` `proto=all` `target=ACCEPT`，`dest_ip=<该 MAC 的全部全球地址>/128` |

**精确绑定**：`dest_ip` 写入该 MAC 在 LAN 邻居表中的全部全球地址（包括隐私/临时地址），
地址轮换或前缀变化后由 monitor /「全部同步」自动更新。
fw4 的 `dest_mac` 在 forward 链不生效（二层头已被 bridge 去掉），所以只能按地址绑定。

**不再生成出站规则**：`lan → wan` 区域转发本身是 ACCEPT，出站规则没有实际作用，已移除。

**前置条件**：需先禁用允许全部 IPv6 `wan → lan` 的全局规则（如 `IPV6`），否则列表外设备同样能入站。

## 运行模式（事件驱动，默认不轮询）

- `ipv6fix monitor` 是默认服务：每 `interval` 秒**只读取**一次 WAN IPv6 与 `proxy_ndp` 状态，
  **状态未变化时不写日志、不做任何改动**；只有状态翻转（如 WAN IPv6 丢失、`proxy_ndp` 变 0）
  才触发一次修复。
- 健康轮次不产生日志，日志只记录实际修复动作和状态翻转。
- 日志按 `log_max_kb` 截断、保留 `log_keep` 份；`log_max_kb=0` 可完全关闭日志。
- hotplug 脚本仍会在 WAN 区域接口 `ifup` 时触发一次检查。

## 文件

| 路径 | 作用 |
|---|---|
| `luasrc/controller/ipv6fix.lua` | LuCI 菜单与 status/repair/save 接口 |
| `luasrc/view/ipv6fix/index.htm` | 页面（顶部标签：修复 / 防火墙） |
| `root/usr/sbin/ipv6fix` | 修复脚本（核心逻辑） |
| `root/etc/init.d/ipv6fix` | procd 服务，运行 monitor（事件驱动） |
| `root/etc/hotplug.d/iface/90-ipv6fix` | WAN 区域接口 ifup 后触发修复 |
| `root/etc/config/ipv6fix` | UCI 默认配置 |

## 配置

`/etc/config/ipv6fix` 的 `main` 段：

- `enabled`：启用自动修复（默认 `1`）
- `interval`：状态检查间隔秒数（默认 `30`）
- `cooldown`：同一设备 `proxy_ndp` 修复冷却秒数（默认 `300`）
- `wan_retry`：WAN 接口 `ifup` 冷却秒数（默认 `300`）
- `cpu_threshold`：`odhcpd` CPU 百分比阈值（默认 `80`）
- `wan_zone`： firewall 区域名（默认 `wan`）
- `log_max_kb`：单个日志文件上限 KB（默认 `256`，`0` = 关闭日志）
- `log_keep`：保留的旧日志份数（默认 `1`）

防火墙设备规则存放在 `/etc/config/ipv6fix` 的 `config device` 段；
对应的 fw4 规则只以 `ipv6fix_<mac>_in` 命名（入站）。
如果已有全局 `IPV6` 放行规则，按 MAC 规则不会额外收紧访问，页面会给出提示。

## 注意

自动修复会执行 `ifup` 和/或重启 `odhcpd`，会造成 IPv6 短暂中断；IPv4 不受影响。
第一次部署后可在页面关闭「启用自动修复」，只使用手动「立即修复」。
