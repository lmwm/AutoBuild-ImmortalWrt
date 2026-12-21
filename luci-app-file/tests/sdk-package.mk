# SPDX-License-Identifier: GPL-2.0-only
#
# File（本仓库 luci-app-file 应用源码）的独立 SDK 打包 Makefile。
#
# 为什么不用应用包里自带的 Makefile：
#   应用包 Makefile 是标准 LuCI 应用形式（include $(TOPDIR)/feeds/luci/luci.mk），
#   在 OpenWrt/ImmortalWrt 完整源码树里可直接 `make package/luci-app-file/compile`；
#   但独立 SDK 不带 feeds、没有 luci.mk。这里改用标准 include/package.mk 并复刻 luci.mk 的
#   安装规则（htdocs → /www、root → /），外加 ucode 后端 → /usr/share/ucode/luci/controller/，
#   产物是标准 .apk。
#
# 2026-12-21 起插件整体迁到 ucode + JS：不再安装 luasrc、不再依赖 luci-compat。
#
# 用法（WSL Debian）：
#   应用包整份源码 → $SDK/package/file/src/
#   本文件 → $SDK/package/file/Makefile
#   cd $SDK && make package/file/compile
#   产物：bin/packages/aarch64_cortex-a53/base/luci-app-file-1.0-r14.apk

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-file
PKG_VERSION:=1.0
PKG_RELEASE:=18
PKG_LICENSE:=MIT
PKGARCH:=all
PKG_SOURCE:=
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)

include $(INCLUDE_DIR)/package.mk

define Package/$(PKG_NAME)
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI app for File Management (ucode + JS, zh-cn bundled)
  DEPENDS:=+rpcd +rpcd-mod-ucode +ucode +ucode-mod-fs +ucode-mod-uci
  PKGARCH:=all
endef

define Package/$(PKG_NAME)/description
  File management for LuCI (ucode + JS): browse, upload, download, rename, delete,
  compress/extract, permissions and file properties. Simplified UI, bundled zh-cn catalog.
endef

define Build/Prepare
	rm -rf $(PKG_BUILD_DIR)
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./src/* $(PKG_BUILD_DIR)/
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/$(PKG_NAME)/install
	$(INSTALL_DIR) $(1)/usr/share/rpcd/ucode
	$(CP) $(PKG_BUILD_DIR)/ucode/filemgmt.uc $(1)/usr/share/rpcd/ucode/filemgmt.uc
	$(INSTALL_DIR) $(1)/www
	$(CP) $(PKG_BUILD_DIR)/htdocs/* $(1)/www/
	$(INSTALL_DIR) $(1)/
	$(CP) $(PKG_BUILD_DIR)/root/* $(1)/
	# rpcd 会忽略全局可写的 ucode 插件与 ACL（"Ignoring ucode script ... because it is
	# world writable"）。Windows 挂载盘复制出来的源码可能是 0666/0777，这里显式收紧权限。
	chmod 644 $(1)/usr/share/rpcd/ucode/filemgmt.uc
	chmod 644 $(1)/usr/share/rpcd/acl.d/luci-app-file.json
	chmod 644 $(1)/usr/share/luci/menu.d/luci-app-file.json
	chmod 644 $(1)/www/luci-static/resources/view/file/overview.js
	chmod 644 $(1)/www/luci-static/resources/file/file.css
	chmod 644 $(1)/www/luci-static/resources/file/icons/*.svg
endef

# 复刻 luci.mk 的默认 postinst：清 LuCI 缓存并让 rpcd 重新加载菜单/ACL 与 ucode 插件，
# 否则装完要手动重启 rpcd 才能在 LuCI 菜单里看到新应用。
# 不写 uhttpd 配置：超时沿用 uhttpd 包自带默认值（script_timeout=60、network_timeout=30）。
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

$(eval $(call BuildPackage,$(PKG_NAME)))
