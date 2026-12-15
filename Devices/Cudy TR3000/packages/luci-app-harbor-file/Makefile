include $(TOPDIR)/rules.mk

# 本目录是 AutoBuild-ImmortalWrt 维护的 luci-app-harbor-file 完整 LuCI 应用源码：
# 上游 destan19/luci-app-harbor-file（385151f）+ Argon 3.x 皮肤 + 精简 UI + 内置中文语言包。
# 放进 OpenWrt/ImmortalWrt 源码树的 package/ 下即可按标准 LuCI 应用编译：
#   make package/luci-app-harbor-file/compile V=s
# 只用 SDK（不带 feeds/luci.mk）时改用 tests/sdk-package.mk。

LUCI_TITLE:=LuCI app for Harbor File (simplified UI, zh-cn bundled)
LUCI_PKGARCH:=all
LUCI_DEPENDS:=+luci-compat

PKG_NAME:=luci-app-harbor-file
PKG_VERSION:=1.0
PKG_RELEASE:=4
PKG_LICENSE:=MIT

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
