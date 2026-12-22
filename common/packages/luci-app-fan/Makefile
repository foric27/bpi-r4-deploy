# Copyright (C) 2016 OpenWrt.org
#
# This is free software, licensed under the Apache License, Version 2.0.
#
# Перенесено из MedyMa/luci-app, каталог Luci-app/luci-app-fan
# (апстрим — см. LINKS.md, ветка main, коммит
# 93a69be27b4c8b0806c5c7dbd28e7e957bed3e6d), лицензия Apache-2.0,
# копирайты авторов сохранены.
#
# Что изменено для bpi-r4-deploy:
#   - режим monitor по умолчанию: страница и rpcd только читают sysfs;
#   - запись PWM разрешена только при явном mode=manual — защита от конфликта
#     с cooling-maps ядра (cpu_thermal, DTS BPI-R4: trips 40/85/115 °C);
#   - убраны режимы smart/turbo и правка trip points ядра; обороты без
#     тахометра оцениваются в rpcd по pwm_raw и max_rpm (в UI — «≈ N»);
#   - убрана неиспользуемая зависимость coreutils-stat;
#   - po/zh_Hans заменён на po/ru, интерфейс и комментарии на русском.

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-fan
PKG_VERSION:=0.2.0
PKG_RELEASE:=4
PKG_LICENSE:=Apache-2.0
PKG_LICENSE_FILES:=LICENSE

LUCI_TITLE:=LuCI fan control (BPI-R4, monitor/manual)
LUCI_DESCRIPTION:=Read-only pwm-fan telemetry with explicit manual PWM override for Banana Pi BPI-R4
LUCI_DEPENDS:=+luci-base
LUCI_PKGARCH:=all
PKG_MAINTAINER:=MedyMa / bpi-r4-deploy
LUCI_MAINTAINER:=MedyMa / bpi-r4-deploy

define Package/luci-app-fan/conffiles
/etc/config/luci-fan
endef

define Build/Prepare/$(PKG_NAME)
	chmod 0755 $(PKG_BUILD_DIR)/root/etc/init.d/luci-fan
	chmod 0755 $(PKG_BUILD_DIR)/root/etc/uci-defaults/luci-fan
	chmod 0755 $(PKG_BUILD_DIR)/root/usr/libexec/fan-control
	chmod 0755 $(PKG_BUILD_DIR)/root/usr/libexec/rpcd/luci.fan
endef

define Package/luci-app-fan/postinst
#!/bin/sh
if [ -z "$$IPKG_INSTROOT" ]; then
	for runtime_file in \
		/etc/init.d/luci-fan \
		/etc/uci-defaults/luci-fan \
		/usr/libexec/fan-control \
		/usr/libexec/rpcd/luci.fan
	do
		[ -f "$$runtime_file" ] && chmod 0755 "$$runtime_file"
	done
	rm -rf /tmp/luci-modulecache/ /var/luci-modulecache/
	rm -f /tmp/luci-indexcache /tmp/luci-indexcache.* /var/luci-indexcache.* 2>/dev/null
	/etc/init.d/luci-fan enable 2>/dev/null
	/etc/init.d/luci-fan start >/dev/null 2>&1 || true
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
