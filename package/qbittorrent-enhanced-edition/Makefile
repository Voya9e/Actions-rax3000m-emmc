include $(TOPDIR)/rules.mk

PKG_NAME:=qbittorrent-enhanced-edition
PKG_VERSION:=5.3.1.10
PKG_RELEASE:=1
PKG_SOURCE:=qbittorrent-enhanced-nox-$(PKG_VERSION)-aarch64-musl.zip
PKG_SOURCE_URL_FILE:=qbittorrent-enhanced-nox_aarch64-linux-musl_static.zip
PKG_SOURCE_URL:=https://github.com/c0re100/qBittorrent-Enhanced-Edition/releases/download/release-$(PKG_VERSION)
PKG_HASH:=d751e554daeaa0f53c102acf2a6c7d2c43891056b48cdf3a45c145e66035c707
PKG_LICENSE:=GPL-3.0-or-later

include $(INCLUDE_DIR)/package.mk

define Package/qbittorrent-enhanced-edition
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=BitTorrent
  TITLE:=qBittorrent Enhanced Edition (static nox build)
  URL:=https://github.com/c0re100/qBittorrent-Enhanced-Edition
  DEPENDS:=@aarch64 +ca-bundle +flock
  USERID:=qbt-enhanced:qbt-enhanced
endef

define Package/qbittorrent-enhanced-edition/conffiles
/etc/config/qbittorrent
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	unzip -p "$(DL_DIR)/$(PKG_SOURCE)" qbittorrent-nox > "$(PKG_BUILD_DIR)/qbittorrent-nox"
	$(TARGET_CROSS)readelf -h "$(PKG_BUILD_DIR)/qbittorrent-nox" | grep -q 'Machine:.*AArch64'
endef

define Build/Compile
endef

define Package/qbittorrent-enhanced-edition/install
	$(INSTALL_DIR) $(1)/usr/bin $(1)/etc/config $(1)/etc/init.d $(1)/usr/libexec $(1)/usr/share/licenses/qbittorrent-enhanced-edition
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/qbittorrent-nox $(1)/usr/bin/qbittorrent-nox
	$(INSTALL_CONF) ./files/qbittorrent.config $(1)/etc/config/qbittorrent
	$(INSTALL_BIN) ./files/qbittorrent.init $(1)/etc/init.d/qbittorrent
	$(INSTALL_BIN) ./files/qbittorrent-run $(1)/usr/libexec/qbittorrent-run
	$(INSTALL_DATA) ./licenses/* $(1)/usr/share/licenses/qbittorrent-enhanced-edition/
endef

$(eval $(call BuildPackage,qbittorrent-enhanced-edition))
