# This is free software, licensed under the Apache License, Version 2.0.

# Пакет перенесён из проекта MedyMa/luci-app, каталог Luci-app/luci-app-sfp-status,
# ветка main (https://github.com/MedyMa/luci-app); оригинал распространяется по
# лицензии Apache-2.0, заголовки и копирайты сохранены.
# Что изменено относительно оригинала:
#   * полная русификация: каталог po/zh_Hans заменён на po/ru (китайский перевод
#     не переносится), комментарии в коде и скриптах переведены на русский;
#   * адаптация под Banana Pi BPI-R4 (MT7988A): по умолчанию опрашиваются оба
#     порта SFP+ из нашего DTS — sfp-wan (gmac2) и sfp-lan (gmac1),
#     автопоиск по всем netdev остаётся только запасным вариантом;
#   * бэкенд обходится без coreutils: свежесть кэша проверяется busybox-командой
#     date -r вместо stat -c %Y.

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-sfp-status
PKG_VERSION:=0.1.0
PKG_RELEASE:=33
PKG_LICENSE:=Apache-2.0
LUCI_PKGARCH:=all

LUCI_TITLE:=LuCI SFP status monitor
LUCI_DESCRIPTION:=Overview and detailed DOM status for SFP modules
LUCI_DEPENDS:=+luci-base +ethtool-full

define Build/Prepare/$(PKG_NAME)
	$(call Build/Prepare/Default)
	chmod 0755 $(PKG_BUILD_DIR)/root/etc/uci-defaults/40_luci-sfp-status
	chmod 0755 $(PKG_BUILD_DIR)/root/usr/libexec/rpcd/luci.sfp-status
endef

define Package/$(PKG_NAME)/conffiles
/etc/config/sfp-status
endef

define Package/$(PKG_NAME)/postinst
#!/bin/sh
if [ -z "$$IPKG_INSTROOT" ]; then
	[ -f /etc/uci-defaults/40_luci-sfp-status ] && chmod 0755 /etc/uci-defaults/40_luci-sfp-status
	[ -f /usr/libexec/rpcd/luci.sfp-status ] && chmod 0755 /usr/libexec/rpcd/luci.sfp-status
	rm -rf /tmp/luci-sfp-status
	uci -q delete sfp-status.settings.interface
	uci -q commit sfp-status
	rm -rf /tmp/luci-modulecache/ /var/luci-modulecache/
	rm -f /tmp/luci-indexcache /tmp/luci-indexcache.* /var/luci-indexcache.* 2>/dev/null
	[ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd reload >/dev/null 2>&1 || true
fi
exit 0
endef

# Не минифицировать JS: в конце файлов add_files() дописывает метку сборки
# (комментарий). Минификатор её вырезает, файл не меняется между сборками —
# и браузер держит старую страницу LuCI по Last-Modified. Без минификации
# метка сохраняется, содержимое меняется, кэш инвалидируется.
LUCI_MINIFY_JS:=0

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
