#!/bin/sh
#
# Basic static verification for luci-app-ipv6fix.
# Usage: sh tests/verify.sh

set -eu
APP=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)

for file in \
	"$APP/Makefile" \
	"$APP/luasrc/controller/ipv6fix.lua" \
	"$APP/luasrc/view/ipv6fix/index.htm" \
	"$APP/root/usr/sbin/ipv6fix" \
	"$APP/root/etc/init.d/ipv6fix" \
	"$APP/root/etc/hotplug.d/iface/90-ipv6fix" \
	"$APP/root/etc/config/ipv6fix"; do
	[ -f "$file" ] || { echo "[ERROR] missing: $file"; exit 1; }
done

# 单入口：不应再有独立的防火墙模板
[ ! -f "$APP/luasrc/view/ipv6fix/firewall.htm" ] \
	|| { echo "[ERROR] standalone firewall.htm should be merged into index.htm"; exit 1; }

grep -q '^include \$(TOPDIR)/feeds/luci/luci.mk' "$APP/Makefile" \
	|| { echo "[ERROR] Makefile is not a standard LuCI app Makefile"; exit 1; }

for script in \
	"$APP/root/usr/sbin/ipv6fix" \
	"$APP/root/etc/init.d/ipv6fix" \
	"$APP/root/etc/hotplug.d/iface/90-ipv6fix" \
	"$APP/root/etc/uci-defaults/90-ipv6fix"; do
	sh -n "$script" || { echo "[ERROR] shell syntax: $script"; exit 1; }
done

if command -v luac5.1 >/dev/null 2>&1; then
	luac5.1 -p "$APP/luasrc/controller/ipv6fix.lua" \
		|| { echo "[ERROR] Lua syntax: controller/ipv6fix.lua"; exit 1; }
fi

TEMPLATE="$APP/luasrc/view/ipv6fix/index.htm"
grep -q '<%+header%>' "$TEMPLATE" || { echo "[ERROR] template header missing"; exit 1; }
grep -q '<%+footer%>' "$TEMPLATE" || { echo "[ERROR] template footer missing"; exit 1; }

# 顶部标签：使用 LuCI 标准 cbi-tabmenu（与接口页一致）
grep -q 'class="cbi-tabmenu"' "$TEMPLATE" \
	|| { echo "[ERROR] standard cbi-tabmenu missing"; exit 1; }
grep -q 'data-pane="repair"' "$TEMPLATE" \
	|| { echo "[ERROR] repair tab missing"; exit 1; }
grep -q 'data-pane="firewall"' "$TEMPLATE" \
	|| { echo "[ERROR] firewall tab missing"; exit 1; }
if grep -qE 'ipv6fix-tabs|ipv6fix-tab[ {"]' "$TEMPLATE"; then
	echo "[ERROR] custom tab classes should be removed"; exit 1
fi
grep -q 'id="pane-repair"' "$TEMPLATE" \
	|| { echo "[ERROR] repair pane missing"; exit 1; }
grep -q 'id="pane-firewall"' "$TEMPLATE" \
	|| { echo "[ERROR] firewall pane missing"; exit 1; }

# 不应再有任何定时轮询
if grep -q 'setInterval' "$TEMPLATE"; then
	echo "[ERROR] template still contains setInterval polling"; exit 1
fi

# 快速选择设备：下拉 + hosts 接口
grep -q 'id="pick-host"' "$TEMPLATE" \
	|| { echo "[ERROR] MAC picker missing"; exit 1; }
grep -q 'ipv6fix/hosts' "$TEMPLATE" \
	|| { echo "[ERROR] hosts endpoint not referenced"; exit 1; }

# 控制器：单入口 + 新接口 + 旧地址重定向
grep -q 'admin", "services", "ipv6fix"' "$APP/luasrc/controller/ipv6fix.lua" \
	|| { echo "[ERROR] main menu entry missing"; exit 1; }
grep -q 'ipv6fix_firewall' "$APP/luasrc/controller/ipv6fix.lua" \
	|| { echo "[ERROR] legacy firewall redirect missing"; exit 1; }
for endpoint in hosts firewall_status firewall_add firewall_delete firewall_sync; do
	grep -q "\"$endpoint\"" "$APP/luasrc/controller/ipv6fix.lua" \
		|| { echo "[ERROR] controller endpoint missing: $endpoint"; exit 1; }
done

# 脚本：事件驱动 monitor、日志上限、hosts 子命令
for token in 'monitor()' 'log_rotate()' 'hosts()' 'repair auto quiet'; do
	grep -qF "$token" "$APP/root/usr/sbin/ipv6fix" \
		|| { echo "[ERROR] ipv6fix missing token: $token"; exit 1; }
done

# init 服务应跑 monitor 而非 watchdog
grep -q 'ipv6fix monitor' "$APP/root/etc/init.d/ipv6fix" \
	|| { echo "[ERROR] init script should start monitor"; exit 1; }

# 配置项
for opt in log_max_kb log_keep; do
	grep -q "$opt" "$APP/root/etc/config/ipv6fix" \
		|| { echo "[ERROR] config option missing: $opt"; exit 1; }
done

# 只保留入站规则：脚本不得再生成出站规则（_out / 出站）
if grep -qE 'ipv6fix_.*_out|出站' "$APP/root/usr/sbin/ipv6fix"; then
	echo "[ERROR] outbound rule logic should be removed from ipv6fix"; exit 1
fi
# 页面不得再引用 out_state；说明文字允许提到“不生成出站规则”
if grep -q 'out_state' "$TEMPLATE"; then
	echo "[ERROR] out_state should not be referenced in template"; exit 1
fi

# Argon 主题会给全局 h2/h3 套卡片外观（背景/圆角/阴影/内边距，h3 还带 width:100%）。
# 插件卡片标题必须显式重置这些属性，否则每个标题会再叠出一个空白卡片边框。
for prop in 'background: transparent' 'border: 0' 'border-radius: 0' 'box-shadow: none' 'padding: 0' 'width: auto'; do
	grep -qF "$prop" "$TEMPLATE" \
		|| { echo "[ERROR] card heading reset missing: $prop"; exit 1; }
done
# 深色模式必须走 Argon 的 data-argon-mode 标记，旧 data-darkmode 选择器从未生效
if grep -q 'data-darkmode' "$TEMPLATE"; then
	echo "[ERROR] obsolete data-darkmode selector should be removed"; exit 1
fi
# 颜色必须取自 Argon token（var(--...)），不得再写死十六进制色值（var() 兜底除外）
if grep -nE '(^|[^-])(background|border|color):[^;]*#[0-9a-fA-F]{3,6}' "$TEMPLATE" \
	| grep -vE 'var\(' | grep -q .; then
	echo "[ERROR] hard-coded colors found outside var() fallbacks"; exit 1
fi

# 日志只允许落在内存文件系统 /tmp 下（tmpfs），不得配置闪存路径
grep -qF 'LOG_FILE=/tmp/log/ipv6fix.log' "$APP/root/usr/sbin/ipv6fix" \
	|| { echo "[ERROR] default log path must be /tmp/log/ipv6fix.log"; exit 1; }
grep -q '/tmp/?' "$APP/root/usr/sbin/ipv6fix" \
	|| { echo "[ERROR] log_file guard for /tmp missing"; exit 1; }
grep -q '*) LOG_FILE=/tmp/log/ipv6fix.log ;;' "$APP/root/usr/sbin/ipv6fix" \
	|| { echo "[ERROR] non-tmpfs log_file must fall back to /tmp/log/ipv6fix.log"; exit 1; }
grep -q "/tmp/log/ipv6fix.log" "$APP/root/etc/config/ipv6fix" \
	|| { echo "[ERROR] default config log_file must be in /tmp"; exit 1; }

echo "[OK] luci-app-ipv6fix static checks passed"
