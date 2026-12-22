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
- тип модуля человекочитаемой строкой: оптика (одномод/многомод по
  `Transceiver type` или `length_type`: `SMF` — одномод, `OM1`–`OM5` — многомод;
  длина волны и дальность, если модуль их сообщает) или DAC (пассивный/активный,
  длина);
- состояние здоровья модуля (`ok` / `warning` / `alarm` / `unknown`) значком
  LuCI: `label-success`, `label-warning`, `label-danger`, нейтральный ярлык;
- дату выпуска из `Date code` (формат `YYMMDD` → `ДД.ММ.ГГГГ`; для сырого
  дампа — байты 84–89 страницы A0h);
- допустимый диапазон и запас до предупреждения для температуры, напряжения,
  тока смещения и мощностей RX/TX (если модуль отдаёт пороги);
- счётчики ошибок линии (`ethtool -S`) — только ненулевые, плюс общий итог;
- дополнительный блок «Подробно»: серийный номер, версия, OUI, разъём, тип
  трансивера, поддержка DOM;
- скорость линка (`ethtool <if>`, при отсутствии — `/sys/class/net/<if>/speed`);
- если модулей нет — строку состояния с причиной.

Данные берутся из `ethtool -m <if>` (DOM/EEPROM), `ethtool -S <if>` (счётчики
ошибок) и `ethtool <if>` (линк).
Для EEPROM-дампов без готового вывода DOM идентификация (вендор, PN, SN,
`Date code`) декодируется из страницы A0h, а значения диагностики/DOM
(температура, напряжение, ток смещения, TX/RX) — из страницы A2h, если в
A0h выставлен бит DOM (байт 92, бит 6): это байты 96–104 A2h, то есть смещения
352–361 совмещённого дампа A0h+A2h. Пороги, флаги и `health` в этом режиме не
декодируются (`health` — «нет данных»).

## Состояние здоровья и среда

`media` — тип среды по данным модуля:

- `optical` — если `Optical diagnostics support: Yes`;
- `dac` — если в `Connector` или `Transceiver type` есть `Copper` или
  `Passive Cable`;
- `unknown` — иначе.

`health` считается так:

1. если модуль заявил `Alarm/warning flags implemented: Yes`, авторитетны
   20 флагов: любой `… high/low alarm: On` → `alarm`, любой
   `… high/low warning: On` → `warning`, иначе `ok`;
2. если флагов нет, но есть пороги — текущие значения сравниваются с
   warning- и alarm-порогами (температура, напряжение, ток смещения,
   мощности RX/TX): выход за warning → `warning`, за alarm → `alarm`;
3. для модуля без DOM (пассивный DAC) → `unknown`: это норма, а не ошибка.

Ошибки линии поднимают общее состояние минимум до `warning`.

## Счётчики ошибок линии

Из всего вывода `ethtool -S <if>` берутся только `rx_fcs_errors`,
`rx_short_errors`, `rx_long_errors`, `rx_checksum_errors`, `rx_overflow`,
`tx_skip`, `tx_collisions`, а также `tx_bytes`, `tx_packets`, `rx_bytes`,
`rx_packets` для контекста. В JSON это объект `errors`, сумма ошибок
`errors_total` и состояние `errors_health` (`ok` при нуле, иначе `warning`).
Если интерфейс не поддерживает `ethtool -S` или счётчиков нет — ключ `errors`
отсутствует, блок в интерфейсе не показывается.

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
`grep`, `tr`, `cat`, `mkdir`, `chmod`, `rm` (busybox) и `uci`; библиотека
`jshn.sh` из libubox. `coreutils` не нужен. Кэш ответов (5 с) лежит в
`/tmp/luci-sfp-status` с правами 0700 и владельцем root; симлинки и чужой
каталог не используются (кэш отключается).

## Проверка на роутере

```sh
ubus -v list luci.sfp-status
ubus call luci.sfp-status getStatuses '{}'
ethtool -m sfp-wan
ethtool -S sfp-wan
```

## Сборка

Каталог копируется в `openwrt/package/` шагом сборки проекта, затем:

```sh
make package/luci-app-sfp-status/compile V=s
```

Пакет ставится вместе с `luci-i18n-sfp-status-ru` (при `CONFIG_LUCI_LANG_ru=y`).
