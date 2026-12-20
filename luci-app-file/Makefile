include $(TOPDIR)/rules.mk

# 本目录是 AutoBuild-ImmortalWrt 维护的 luci-app-file 完整 LuCI 应用源码：
# 上游 destan19/luci-app-harbor-file（385151f）+ Argon 3.x token 主题 + 页头标题行 +
# 精简 UI + 删除设置页（配置固化为常量）+ 内置中文语言包。
# 放进 OpenWrt/ImmortalWrt 源码树的 package/ 下即可按标准 LuCI 应用编译：
#   make package/luci-app-file/compile V=s
# 只用 SDK（不带 feeds/luci.mk）时改用 tests/sdk-package.mk。

LUCI_TITLE:=LuCI app for File (simplified UI, zh-cn bundled)
LUCI_PKGARCH:=all
LUCI_DEPENDS:=+luci-compat

PKG_NAME:=luci-app-file
PKG_VERSION:=1.0
PKG_RELEASE:=5
PKG_LICENSE:=MIT

include $(TOPDIR)/feeds/luci/luci.mk

# 安装后把 uhttpd 超时固定为用户指定的 600 / 30 秒。
#
# 为什么放在 postinst、而不是插件运行时去写：
#   设置页已删除，本插件不该在用户操作时改 web 服务器配置；而 uhttpd 的
#   script_timeout 决定了 CGI/Lua 脚本的最长执行时间，大文件上传/解压需要它足够大。
#   这里一次性写入 uci，仅在值不同的时候 commit + reload，避免每次装包都重启 web 服务。
define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	# uhttpd 超时：script_timeout=600（大文件操作）、network_timeout=30
	if [ -f /etc/config/uhttpd ]; then
		changed=0
		cur_script=$$(uci -q get uhttpd.main.script_timeout)
		cur_net=$$(uci -q get uhttpd.main.network_timeout)
		[ "$$cur_script" = "600" ] || { uci -q set uhttpd.main.script_timeout='600'; changed=1; }
		[ "$$cur_net" = "30" ] || { uci -q set uhttpd.main.network_timeout='30'; changed=1; }
		if [ "$$changed" = "1" ]; then
			uci -q commit uhttpd
			/etc/init.d/uhttpd reload >/dev/null 2>&1
			logger -t luci-app-file "uhttpd timeout set to script=600 network=30"
		fi
	fi
	rm -f /tmp/luci-indexcache.*
	rm -rf /tmp/luci-modulecache/
	/etc/init.d/rpcd reload 2>/dev/null
	exit 0
}
endef

# call BuildPackage - OpenWrt buildroot signature
