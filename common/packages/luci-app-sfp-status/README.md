# luci-app-sfp-status

LuCI-приложение для Banana Pi BPI-R4 (MT7988A): показывает DOM-телеметрию
модулей SFP+ на странице **Статус → Обзор**.

Источник: проект `MedyMa/luci-app`, каталог `Luci-app/luci-app-sfp-status`
(ветка `main`), лицензия Apache-2.0 — заголовки и копирайты сохранены.
Отличия от оригинала: русский перевод вместо китайского, порты SFP+ по
умолчанию взяты из нашего DTS, бэкенд использует только busybox-утилиты.

## Что показывает

- модель модуля (производитель и партномер), температура, напряжение,
  ток смещения, мощности приёма и передачи;
- скорость линка (`ethtool <if>`, при отсутствии — `/sys/class/net/<if>/speed`);
- если модулей нет — строку состояния с причиной.

Данные берутся из `ethtool -m <if>` (DOM/EEPROM) и `ethtool <if>` (линк).
Для EEPROM-дампов без готового вывода DOM значения декодируются из байтов
страницы A0.

## Порты по умолчанию

Список опрашиваемых интерфейсов задан в `/etc/config/sfp-status`:

```
config settings 'settings'
	option overview_enabled '1'
	list interfaces 'sfp-wan'
	list interfaces 'sfp-lan'
```

`sfp-wan` (gmac2) и `sfp-lan` (gmac1) — имена netdev из DTS платы
(`openwrt,netdev-name`). Если список пуст, бэкенд возвращается к автопоиску:
перебирает `eth*`/`lan*`/`wan*`/`sfp*` и оставляет только интерфейсы, у которых
`ethtool -m` отдаёт DOM-данные.

## Файлы

- `root/usr/libexec/rpcd/luci.sfp-status` — бэкенд rpcd, ubus-объект
  `luci.sfp-status` с методами `getInterfaces`, `getStatus`, `getStatuses`;
- `htdocs/luci-static/resources/view/status/include/15_sfp.js` — блок обзора;
- `root/usr/share/rpcd/acl.d/luci-app-sfp-status.json` — права ACL (чтение UCI
  и ubus);
- `root/etc/uci-defaults/40_luci-sfp-status` — значения по умолчанию при первой
  загрузке;
- `po/ru/sfp-status.po` — русский перевод;
- `/etc/config/sfp-status` — конфигурация (conffile, при обновлении сохраняется).

## Зависимости

`+luci-base +ethtool-full`. Внешние команды бэкенда: `ethtool`, `awk`, `date`,
`grep`, `tr`, `mkdir`, `rm` (busybox) и `uci`; библиотека `jshn.sh` из libubox.
`coreutils` не нужен.

## Проверка на роутере

```sh
ubus -v list luci.sfp-status
ubus call luci.sfp-status getStatuses '{}'
ethtool -m sfp-wan
```

## Сборка

Каталог копируется в `openwrt/package/` шагом сборки проекта, затем:

```sh
make package/luci-app-sfp-status/compile V=s
```

Пакет ставится вместе с `luci-i18n-sfp-status-ru` (при `CONFIG_LUCI_LANG_ru=y`).
