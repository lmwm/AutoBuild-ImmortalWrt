include $(TOPDIR)/rules.mk

# 本目录是 AutoBuild-ImmortalWrt 维护的 luci-app-file 完整 LuCI 应用源码：
# 上游 destan19/luci-app-harbor-file（385151f）+ Argon 3.x token 主题 + 页头标题行 +
# 精简 UI + 删除设置页（配置固化为常量）+ 内置中文语言包。
# 放进 OpenWrt/ImmortalWrt 源码树的 package/ 下即可按标准 LuCI 应用编译：
#   make package/luci-app-file/compile V=s
# 只用 SDK（不带 feeds/luci.mk）时改用 tests/sdk-package.mk。

LUCI_TITLE:=LuCI app for File Management (simplified UI, zh-cn bundled)
LUCI_PKGARCH:=all
LUCI_DEPENDS:=+luci-compat

PKG_NAME:=luci-app-file
PKG_VERSION:=1.0
PKG_RELEASE:=13
PKG_LICENSE:=MIT

include $(TOPDIR)/feeds/luci/luci.mk

# 本插件不改 uhttpd 配置，超时沿用 uhttpd 包自己的默认值
# （/rom/etc/config/uhttpd 出厂：script_timeout=60、network_timeout=30）。
# postinst 只做 luci.mk 的默认动作：清缓存 + 重载 rpcd，否则装完菜单不出现。
define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	rm -f /tmp/luci-indexcache.*
	rm -rf /tmp/luci-modulecache/
	/etc/init.d/rpcd reload 2>/dev/null
	exit 0
}
endef

# call BuildPackage - OpenWrt buildroot signature
