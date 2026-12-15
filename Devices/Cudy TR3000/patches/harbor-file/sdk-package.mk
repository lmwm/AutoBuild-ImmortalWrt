# SPDX-License-Identifier: GPL-2.0-only
#
# Harbor File（destan19/luci-app-harbor-file）+ Argon 皮肤，独立打包用 Makefile。
#
# 为什么不用上游自带的 Makefile：
#   上游 Makefile 依赖 $(TOPDIR)/feeds/luci/luci.mk，而本 SDK（immortalwrt-sdk-25.12.2-filogic）
#   不带 feeds，luci.mk 不存在。这里改用标准 include/package.mk 并复刻 luci.mk 的安装规则
#   （luasrc → /usr/lib/lua/luci、htdocs → /www、root → /），产物是标准 .apk。
#
# 包内容 = 参考仓库 References/luci-app-harbor-file（提交 385151f）
#          + 本仓库 patches/harbor-file 的构建期补丁：
#            · apply-argon-skin.sh   注入 Argon 皮肤（argon-skin.css 已放进 htdocs）
#            · apply-simplify-ui.py  移除侧边栏/快速访问，只保留目录浏览；
#                                   并把合并中文语言包放进 root/usr/lib/lua/luci/i18n/
# 本 Makefile 只负责把已注入补丁的 package/harbor/src 打成一个 apk；src 由
# 维护者手工同步（参考仓库 + 两个补丁脚本），不参与固件构建。

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-harbor-file
PKG_VERSION:=1.0
PKG_RELEASE:=4
PKG_LICENSE:=MIT
PKGARCH:=all
PKG_SOURCE:=
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)

include $(INCLUDE_DIR)/package.mk

define Package/$(PKG_NAME)
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI app for Harbor File (Argon skin, simplified UI, zh-cn bundled)
  DEPENDS:=+luci-compat +luci-lua-runtime
  PKGARCH:=all
endef

define Package/$(PKG_NAME)/description
  Harbor File file manager for LuCI: simplified directory-only UI (sidebar and quick access removed), Argon skin, bundled zh-cn catalog.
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
define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	rm -f /tmp/luci-indexcache.*
	rm -rf /tmp/luci-modulecache/
	/etc/init.d/rpcd reload 2>/dev/null
	exit 0
}
endef

$(eval $(call BuildPackage,$(PKG_NAME)))
