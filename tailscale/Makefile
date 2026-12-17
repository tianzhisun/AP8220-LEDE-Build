include $(TOPDIR)/rules.mk

# Deliberately do not PROVIDE tailscale. Its updater tests apk info --installed
# tailscale and falls back to signed Linux tarballs when that package is absent.
PKG_NAME:=tailscale-official
PKG_VERSION:=@VERSION@
PKG_RELEASE:=2
PKG_LICENSE:=BSD-3-Clause
PKG_SOURCE:=tailscale_$(PKG_VERSION)_arm64.tgz
PKG_SOURCE_URL:=https://pkgs.tailscale.com/stable/
PKG_HASH:=@HASH@

include $(INCLUDE_DIR)/package.mk

# Strip once with the same ARM64 tool used by the independent image check.
RSTRIP:=:

define Package/tailscale-official
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=VPN
  TITLE:=Official Tailscale ARM64 binaries
  URL:=https://tailscale.com
  DEPENDS:=@aarch64 +ca-bundle +kmod-tun
  CONFLICTS:=tailscale
endef

define Build/Prepare
	$(INSTALL_DIR) $(PKG_BUILD_DIR)
	tar -xzf $(DL_DIR)/$(PKG_SOURCE) --strip-components=1 -C $(PKG_BUILD_DIR) \
		tailscale_$(PKG_VERSION)_arm64/tailscale tailscale_$(PKG_VERSION)_arm64/tailscaled
endef

define Build/Configure
endef

define Build/Compile
	aarch64-linux-gnu-strip --strip-all $(PKG_BUILD_DIR)/tailscale $(PKG_BUILD_DIR)/tailscaled
endef

define Package/tailscale-official/conffiles
/etc/config/tailscale
/etc/tailscale/
endef

define Package/tailscale-official/install
	$(INSTALL_DIR) $(1)/usr/bin $(1)/usr/sbin $(1)/etc/init.d $(1)/etc/config
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/tailscale $(PKG_BUILD_DIR)/tailscaled $(1)/usr/bin/
	$(LN) ../bin/tailscale $(1)/usr/sbin/tailscale
	$(LN) ../bin/tailscaled $(1)/usr/sbin/tailscaled
	$(INSTALL_BIN) ./files/tailscale.init $(1)/etc/init.d/tailscale
	$(INSTALL_DATA) ./files/tailscale.conf $(1)/etc/config/tailscale
endef

$(eval $(call BuildPackage,tailscale-official))
