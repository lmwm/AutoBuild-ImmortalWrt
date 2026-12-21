include $(TOPDIR)/rules.mk

# 本目录是 AutoBuild-ImmortalWrt 维护的 luci-app-file 完整 LuCI 应用源码：
# 上游 destan19/luci-app-harbor-file（385151f）+ Argon 3.x token 主题 + 页头标题行 +
# 精简 UI + 删除设置页（配置固化为常量）+ 内置中文语言包。
#
# 2026-12-21 起整体由 Lua + htm 模板迁到 ucode + JS：
#   - 后端：ucode/filemgmt.uc（rpcd 插件 → /usr/share/rpcd/ucode/filemgmt.uc，ubus 对象 filemgmt）
#   - 前端：htdocs/luci-static/resources/view/file/overview.js（LuCI JS 视图）
#   - 路由：root/usr/share/luci/menu.d/luci-app-file.json + root/usr/share/rpcd/acl.d/luci-app-file.json
#   不再依赖 luci-compat 与 luci-lua-runtime。
#
# 放进 OpenWrt/ImmortalWrt 源码树的 package/ 下即可按标准 LuCI 应用编译：
#   make package/luci-app-file/compile V=s
# 只用 SDK（不带 feeds/luci.mk）时改用 tests/sdk-package.mk。

LUCI_TITLE:=LuCI app for File Management (ucode + JS, zh-cn bundled)
LUCI_PKGARCH:=all
LUCI_DEPENDS:=+rpcd +rpcd-mod-ucode +ucode +ucode-mod-fs +ucode-mod-uci

PKG_NAME:=luci-app-file
PKG_VERSION:=1.0
PKG_RELEASE:=17
PKG_LICENSE:=MIT

include $(TOPDIR)/feeds/luci/luci.mk

# postinst 只做 luci.mk 的默认动作：清缓存 + 重载 rpcd，否则装完菜单不出现。
#
# 另外把 rpcd 插件的权限收紧成 644：rpcd 会忽略「全局可写」的 ucode 插件
# （日志会写 "Ignoring ucode script ... because it is world writable"），
# 而 Windows/挂载盘或某些打包环境复制出来的文件可能是 0666。
#
# 不改 uhttpd 配置：超时沿用 uhttpd 包自带默认值（/rom/etc/config/uhttpd 出厂 60/30）。
define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	rm -f /tmp/luci-indexcache.*
	rm -rf /tmp/luci-modulecache/
	chmod 644 /usr/share/rpcd/ucode/filemgmt.uc 2>/dev/null
	chmod 644 /usr/share/rpcd/acl.d/luci-app-file.json 2>/dev/null
	chmod 644 /usr/share/luci/menu.d/luci-app-file.json 2>/dev/null
	/etc/init.d/rpcd reload 2>/dev/null
	exit 0
}
endef

# call BuildPackage - OpenWrt buildroot signature
