# SPDX-License-Identifier: GPL-2.0-only
#
# File（本仓库 luci-app-file 应用源码）的独立 SDK 打包 Makefile。
#
# 为什么不用应用包里自带的 Makefile：
#   应用包 Makefile 是标准 LuCI 应用形式（include $(TOPDIR)/feeds/luci/luci.mk），
#   在 OpenWrt/ImmortalWrt 完整源码树里可直接 `make package/luci-app-file/compile`；
#   但独立 SDK 不带 feeds、没有 luci.mk。这里改用标准 include/package.mk 并复刻 luci.mk 的
#   安装规则（luasrc → /usr/lib/lua/luci、htdocs → /www、root → /），产物是标准 .apk。
#
# 用法（WSL Debian）：
#   应用包整份源码 → $SDK/package/file/src/（含 luasrc、htdocs、root、po）
#   本文件 → $SDK/package/file/Makefile
#   cd $SDK && make package/file/compile
#   产物：bin/packages/aarch64_cortex-a53/base/luci-app-file-1.0-r4.apk

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-file
PKG_VERSION:=1.0
PKG_RELEASE:=5
PKG_LICENSE:=MIT
PKGARCH:=all
PKG_SOURCE:=
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)

include $(INCLUDE_DIR)/package.mk

define Package/$(PKG_NAME)
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI app for File (Argon skin, simplified UI, zh-cn bundled)
  DEPENDS:=+luci-compat +luci-lua-runtime
  PKGARCH:=all
endef

define Package/$(PKG_NAME)/description
  File file manager for LuCI: simplified directory-only UI (sidebar and quick access removed), Argon skin, bundled zh-cn catalog.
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
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci
	$(CP) $(PKG_BUILD_DIR)/luasrc/* $(1)/usr/lib/lua/luci/
	$(INSTALL_DIR) $(1)/www
	$(CP) $(PKG_BUILD_DIR)/htdocs/* $(1)/www/
	$(INSTALL_DIR) $(1)/
	$(CP) $(PKG_BUILD_DIR)/root/* $(1)/
endef

# 复刻 luci.mk 的默认 postinst：清 LuCI 缓存并让 rpcd 重新加载菜单/ACL，
# 否则装完要手动重启 rpcd 才能在 LuCI 菜单里看到新应用。
# 另外把 uhttpd 超时固定为 600 / 30 秒（设置页已删，超时不再由 UI 调整）。
define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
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

$(eval $(call BuildPackage,$(PKG_NAME)))
