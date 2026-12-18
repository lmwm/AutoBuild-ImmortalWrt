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
	"$APP/luasrc/view/ipv6fix/firewall.htm" \
	"$APP/root/usr/sbin/ipv6fix" \
	"$APP/root/etc/init.d/ipv6fix" \
	"$APP/root/etc/hotplug.d/iface/90-ipv6fix" \
	"$APP/root/etc/config/ipv6fix"; do
	[ -f "$file" ] || { echo "[ERROR] missing: $file"; exit 1; }
done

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

for template in \
	"$APP/luasrc/view/ipv6fix/index.htm" \
	"$APP/luasrc/view/ipv6fix/firewall.htm"; do
	grep -q '<%+header%>' "$template" \
		|| { echo "[ERROR] template header missing: $template"; exit 1; }
	grep -q '<%+footer%>' "$template" \
		|| { echo "[ERROR] template footer missing: $template"; exit 1; }
done

grep -q 'ipv6fix_firewall' "$APP/luasrc/controller/ipv6fix.lua" \
	|| { echo "[ERROR] firewall menu entry missing"; exit 1; }

echo "[OK] luci-app-ipv6fix static checks passed"
