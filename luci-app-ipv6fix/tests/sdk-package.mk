# SPDX-License-Identifier: GPL-2.0-only
#
# Standalone SDK packaging Makefile for luci-app-ipv6fix.
# For a full OpenWrt/ImmortalWrt tree, use the standard Makefile in the app root.
# For an SDK without feeds/luci.mk, copy the application to package/ipv6fix/src
# and this file to package/ipv6fix/Makefile, then run:
#   make package/ipv6fix/compile V=s

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-ipv6fix
PKG_VERSION:=1.0
PKG_RELEASE:=10
PKG_LICENSE:=MIT
PKGARCH:=all
PKG_SOURCE:=
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)

include $(INCLUDE_DIR)/package.mk

define Package/$(PKG_NAME)
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI IPv6 repair for WAN flap and odhcpd
  DEPENDS:=+luci-base +luci-compat +rpcd +ubus +ubox +ip-full
  PKGARCH:=all
endef

define Package/$(PKG_NAME)/description
  IPv6 repair helper: resolves WAN networks from the firewall wan zone,
  checks WAN IPv6 and odhcpd health, and repairs on demand or by watchdog.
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
	$(INSTALL_DIR) $(1)/
	$(CP) $(PKG_BUILD_DIR)/root/* $(1)/
endef

define Package/$(PKG_NAME)/conffiles
/etc/config/ipv6fix
endef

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
