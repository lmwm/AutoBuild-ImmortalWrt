include $(TOPDIR)/rules.mk

# luci-app-ipv6fix: WAN/odhcpd IPv6 repair helper.
# Complete LuCI application source, copied by Devices/Cudy TR3000/Build.sh.

LUCI_TITLE:=LuCI IPv6 repair for WAN flap and odhcpd
LUCI_PKGARCH:=all
LUCI_DEPENDS:=+luci-base +luci-compat +rpcd +ubus +ubox +ip-full

PKG_NAME:=luci-app-ipv6fix
PKG_VERSION:=1.0
PKG_RELEASE:=10
PKG_LICENSE:=MIT

define Package/luci-app-ipv6fix/conffiles
/etc/config/ipv6fix
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
