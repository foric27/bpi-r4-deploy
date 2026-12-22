# OpenWrt для Banana Pi BPI-R4 — проводные сборки 4 и 8 ГБ

OpenWrt 25.12 (менеджер пакетов `apk`) с ядром Linux **6.12.119** для платы
**Banana Pi BPI-R4** (MediaTek MT7988A). Собираются только проводные варианты —
под 4 и 8 ГБ RAM: маршрутизатор/коммутатор с двумя портами SFP+ 10G, без Wi-Fi,
PoE/2.5G, модемов и серверных стеков. Внешние ссылки (апстримы, документация,
релизы) собраны в [`LINKS.md`](LINKS.md).

Сборка — одна команда (`./build.sh bpi-r4 wired`), установка — с microSD через
временную систему в NAND на eMMC или NVMe.

> **Статус.** Образ wired **8 ГБ** запускался на BPI-R4 8 ГБ 2026-12-08 и работал;
> детальный чек-лист (оба SFP+, `iperf3`, LED, USB-A, NVMe SMART) не
> документировался. **После этого исправлена ошибка сборки**: пакеты
> `trusted-firmware-a-mt7988-*-comb-4bg` не попадали в метаданные, из-за чего
> `bl2` для 8 ГБ подхватывались из устаревших артефактов, а чистая сборка
> падала. Теперь сборка воспроизводима с нуля (проверено полной чистой сборкой
> 2026-12-09), но образ 8 ГБ, собранный **после** исправления, **на железе ещё
> не проверялся**. Образ **4 ГБ** на железе не проверялся; время загрузки не
> измерялось.

---

## Содержание

- [Что собирается](#что-собирается)
- [Сервисы и порты](#сервисы-и-порты)
- [Диагностика SFP-модулей](#диагностика-sfp-модулей)
- [Чего в образе нет](#чего-в-образе-нет)
- [Совместимость](#совместимость)
- [Как это устроено](#как-это-устроено)
- [DIP-переключатели SW3](#dip-переключатели-sw3)
- [Установка из релизов](#установка-из-релизов)
- [Установка вручную (локально)](#установка-вручную-локально)
- [Обновление (sysupgrade)](#обновление-sysupgrade)
- [Раскладка NVMe](#раскладка-nvme)
- [Восстановление](#восстановление)
- [Сборка](#сборка)
- [Публикация релизов](#публикация-релизов)
- [Структура репозитория](#структура-репозитория)
- [Известные поведения и ограничения](#известные-поведения-и-ограничения)
- [Проверка после установки](#проверка-после-установки)
- [Отчёты об ошибках](#отчёты-об-ошибках)

---

## Что собирается

| Объём RAM | Тег релиза | Образы |
|---|---|---|
| 4 ГБ | `release-4gb-wired` | `…-sdcard.img.gz`, `…-nand-snand-img.bin`, `…-emmc-img.bin`, `…-nvme-img.bin`, `bpi-r4.itb` |
| 8 ГБ | `release-8gb-wired` | те же файлы с `-8gb-` в имени (SD, eMMC, NVMe) и `…-nand-8gb-snand-img.bin` |

Полные имена файлов — в разделе
[Установка вручную (локально)](#установка-вручную-локально) и в самих
установщиках. В релиз также попадают `sha256sums` и `config.buildinfo` (точная
конфигурация сборки).

Размеры образов — по фактическим файлам в `openwrt/bin/targets/mediatek/filogic/`
(сборка 2026-12-13; `nvme-img.bin` в ней ещё старый, 535 МиБ). После правки
`filogic.mk` `nvme-img.bin` — компактная GPT-заготовка: её размер 17 408 Б
измерен `ptgen` из закреплённого дерева.

| Файл | Размер |
|---|---|
| `…-squashfs-sysupgrade.itb`: обычный / `nand-` / `nand-8gb-` / `8gb-` | 24 117 850 / 24 117 865 / 24 117 877 / 24 117 896 Б (23,0 МиБ) |
| `…-sdcard.img.gz` / `…-8gb-sdcard.img.gz` | 26 050 984 / 26 051 944 Б (24,84 / 24,85 МиБ) |
| `…-emmc-img.bin` (4 и 8 ГБ) | 91 226 116 Б (87,0 МиБ) |
| `…-nvme-img.bin` (4 и 8 ГБ) | 17 408 Б (17 КиБ) — компактная GPT-заготовка (p1 256 МиБ + p2 1 ГиБ; система не входит) |
| `…-nand-snand-img.bin` (4 и 8 ГБ) | 28 573 696 Б (27,25 МиБ) |

`snand-img.bin` — 27,25 МиБ, то есть **≤ 128 МиБ** SPI-NAND платы; образ
содержит `bootconf=config-mt7988a-bananapi-bpi-r4` и `boot_nvme`. У eMMC-, NVMe-
и snand-образов размер для 4 и 8 ГБ совпадает, но файлы разные: внутри другой
BL2/FIP и FIT (см. `boards/bpi-r4/filogic.mk`); `.itb` и SD-образ отличаются и
размером. `nvme-img.bin` — только таблица GPT (p1 256 МиБ, p2 1 ГиБ), без
системы: `install-nvme.sh` пересоздаёт p1/p2/p3 по фактическому размеру диска,
а `bpi-r4.itb` пишется в p1 отдельно.

В образе **400 пакетов**: 393 в манифесте сборки
`openwrt-mediatek-filogic.manifest` и 7 device-пакетов платы, которые попадают
только в per-device rootfs (`boards/bpi-r4/filogic.mk`): `kmod-eeprom-at24`,
`kmod-hwmon-pwmfan`, `kmod-i2c-mux`, `kmod-i2c-mux-pca954x`, `kmod-regmap-core`,
`kmod-regmap-i2c`, `kmod-rtc-pcf8563`. Полная таблица с русскими описаниями —
в `PACKAGES.md`.

Что внутри:

- OpenWrt 25.12 (`apk`), ядро Linux **6.12.119**, поверх — фид MediaTek MTK SDK
  (Ethernet, SFP, 10G-PHY, патчи ядра).
- Сеть: два порта **SFP+ 10G** (медь и оптика, 10G/1G), три 1G-порта LAN и WAN
  на встроенном коммутаторе, **PPPoE** для WAN, **IPv6** (`odhcpd-ipv6only`,
  `odhcp6c`), межсетевой экран на **nftables** (`firewall4`).
- Файловые системы: **ext4** (разделы, которые создают установщики) и **F2FS**
  (оверлей `rootfs_data`); для внешних USB-накопителей — `vfat`, `exfat`,
  `ntfs3` (`kmod-fs-vfat`, `kmod-fs-exfat`, `kmod-fs-ntfs3`). Btrfs не
  поддерживается. Носители: microSD, SPI-NAND (система-установщик), eMMC, NVMe.
- SMB-сервер (`ksmbd-server`, служба по умолчанию отключена), QoS через
  **SQM/cake** (`sqm-scripts`, `luci-app-sqm`), веб-интерфейс **LuCI** с
  русскими переводами.
- Для диагностики и эксплуатации: `ethtool-full`, `iperf3`, `tcpdump`, `curl`,
  `htop`, `ip-full`, `lsblk`, `pciutils`, `usbutils`, `sgdisk`, `parted`,
  `mmc-utils`, `smartmontools`, `ksmbd-server`, `sqm-scripts`, `irqbalance`,
  `luci-app-ttyd` (веб-терминал, служба по умолчанию отключена), `e2fsprogs`,
  `mkf2fs`, `f2fsck`.
- TF-A: штатные `trusted-firmware-a-*-comb` и три пакета `-comb-4bg`, которые
  включает `add_config` (из них собираются образы 8 ГБ); Makefile TF-A — из
  закреплённого upstream OpenWrt (не из MTK-фида), с локальными целями
  `-comb-4bg`; свой `filogic.mk` с устройствами `bananapi_bpi-r4`, `-8gb`,
  `-nand`, `-nand-8gb`.

## Сервисы и порты

Всё ниже — состояние **после первой загрузки**: так настраивают скрипты
`boards/bpi-r4/files/etc/uci-defaults/` (в образе `/etc/uci-defaults/`).

- **LuCI** — штатный `uhttpd` на **HTTP 8888 / HTTPS 8443**
  (`91-uhttpd-port`): нестандартные порты, чтобы не занимать 80/443;
  `redirect_https` выключен, `http://192.168.1.1:8888` открывается без
  сертификата. Доступ из LAN, со стороны WAN порты закрыты штатным firewall.
  SSH (`dropbear`) — стандартный порт 22, тоже только из LAN.
- **DNS/DHCP — `dnsmasq-full`**, а не базовый `dnsmasq`: включены DNSSEC,
  DHCPv6, `nftset`, учёт conntrack, `auth`, TFTP; `ipset` и `dnscrypt` выключены.
  В `wired.config` базовый `dnsmasq` помечен
  `# CONFIG_PACKAGE_dnsmasq is not set`, но defconfig сборки всё равно даёт
  `=m`; в per-device rootfs он не попадает (в манифесте только `dnsmasq-full`),
  поэтому конфликта файлов нет.
  IPv6-стек — `odhcpd-ipv6only` и `odhcp6c`.
- **QoS** — SQM/cake (`sqm-scripts` + `luci-app-sqm`) с полным `tc`
  (`tc-full`, а не `tc-tiny`); по умолчанию SQM выключен (`enabled 0`). Второго
  шейпера в образе нет — см. [Чего в образе нет](#чего-в-образе-нет).
- **NTP** (`92-time-ntp`): часовой пояс `MSK-3` / `Europe/Moscow`, клиент
  `sysntpd` включён, сервер времени для LAN тоже (`enable_server=1`, интерфейс
  `lan` — это bridge `br-lan`); серверы `0.ru.pool.ntp.org`,
  `1.ru.pool.ntp.org`, `ntp1.vniiftri.ru`. NTP от DHCP провайдера не
  подмешивается (`use_dhcp=0`).
- **LLDP** (`lldpd` + `luci-app-lldpd`, `90-lldp-snmp-mdns`): опрос `loopback`,
  `lan`, `wan`; `lldp_location='address country RU'`; включены LLDP, CDP, FDP,
  SONMP, EDP. Данные LLDP отдаются и по SNMP через AgentX
  (`/var/run/agentx.sock`).
- **SNMP** (`snmpd-nossl` + `luci-app-snmpd`, утилиты `snmp-utils-nossl`):
  SNMPv1/v2c/v3 (USM), слушает UDP 161 по IPv4 и IPv6. Community по умолчанию:
  `public` — только чтение, `private` — запись **лишь с localhost**.
  `sysLocation='BPI-R4 router'`, `sysContact='admin@bpi-r4.local'`,
  `sysName='bpi-r4'`. Сборка **без TLS** — вынужденная: `lldpd` с интеграцией
  SNMP требует `libnetsnmp-nossl`, а `snmpd-ssl` — `libnetsnmp-ssl`, и эти
  библиотеки конфликтуют, поэтому стоят `snmpd-nossl` и `snmp-utils-nossl`.
  **Смените community (`public`/`private`) и `sysContact`** — значения по
  умолчанию годятся только для закрытой сети.
- **mDNS** (`avahi-nodbus-daemon`, без D-Bus): только `br-lan`
  (`allow-interfaces=br-lan`), reflector выключен. LuCI-интерфейса нет —
  настройка в `/etc/avahi/avahi-daemon.conf`.
- **irqbalance** (`89-irqbalance`): `enabled=1`, `interval=10`,
  `deepestcache=2`; IRQ 221–224 (eth_rx0..3) и 229 (eth_tx) исключены — их
  привязывает MTK-скрипт `/sbin/smp.sh`, иначе службы перетягивали бы их друг у
  друга.
- **Аппаратное ускорение** (`88-hw-offload`): `flow_offloading=1` +
  `flow_offloading_hw=1` — nftables flowtable уходит в **mainline PPE**
  (`mtk_ppe_offload`, в ядре `CONFIG_NET_MEDIATEK_SOC=y`). MTK-драйвера
  `mtkhnat` в образе нет (`CONFIG_NET_MEDIATEK_HNAT` не выставлен) — ускорение
  идёт штатным путём, через mainline PPE. **Ограничение:** offload обходит
  qdisc, поэтому при включённом HW-offload SQM не шейпит — включать нужно одно
  из двух. По умолчанию SQM выключен (`enabled 0`), так что «из коробки»
  конфликта нет.
- **Учёт трафика (`nlbwmon`)** (`98-sysctl-rmem`): netlink-буфер 512 КиБ,
  поэтому при первой загрузке `net.core.rmem_max` поднимается до 524288
  (файл `/etc/sysctl.d/90-nlbwmon-rmem.conf`, применяется
  `/etc/init.d/sysctl` до старта nlbwmon). Без этого ядро урезает буфер до
  212992 и часть учёта теряется.
- **Мониторинг SFP+** (`luci-app-sfp-status`): в LuCI («Статус → Обзор»)
  показывается состояние модулей в портах `sfp-wan` и `sfp-lan` — температура,
  напряжение, ток и оптическая мощность (DOM), модель и серийный номер. Данные
  читаются через `ethtool -m`; страница только смотрит, ничего не настраивает.
  Если модуль не поддерживает DOM, соответствующие поля пустые. Что означают
  поля и как искать неисправность — в разделе
  [Диагностика SFP-модулей](#диагностика-sfp-модулей).
- **Вентилятор** (`luci-app-fan`): раздел «Статус → Управление вентилятором»
  (`Fan Control`) показывает температуру, текущую скважность ШИМ и режим ядра.
  **По умолчанию режим `monitor`** — только чтение: вентилятором управляет ядро
  (thermal-зоны и `cooling-maps` из DTS: 40 °C → 30 %, 85 °C → 50 %,
  115 °C → 100 %). Ручная установка скважности включается явно
  (`mode manual`) и с этого момента может конфликтовать с ядром: при следующем
  срабатывании trip-точки ядро вернёт своё значение. Таходатчика у платы нет:
  обороты **оцениваются** в rpcd по фактической скважности ШИМ (`pwm_raw`) и
  параметру `max_rpm` (по умолчанию 3000 об/мин, настраивается 500–10000) и
  показываются в интерфейсе со знаком «≈» (например, `≈ 1506`); если данные
  недоступны — «—».
- **Отключены по умолчанию** (`94-disable-services`): `ttyd` (веб-терминал,
  порт 7681), `ksmbd` (SMB, порт 445), `rsyncd` (rsync, порт 873), `collectd` и
  `luci_statistics` (сбор статистики). Пакеты остаются в образе, но службы
  выключены (`/etc/init.d/<имя> disable`, у `ttyd` ещё
  `uci set ttyd.@ttyd[0].enable='0'`); пока служба не включена, эти порты не
  слушаются. Включить вручную: `/etc/init.d/<имя> enable` и
  `/etc/init.d/<имя> start`; для `ttyd` перед запуском —
  `uci set ttyd.@ttyd[0].enable='1' && uci commit ttyd`.
- **BusyBox — стандартный**: `CONFIG_BUSYBOX_CUSTOM` не включён, набор апплетов
  дефолтный; `telnet`, `telnetd`, `tftp`, `mpstat`, `vconfig` в образе нет.

## Диагностика SFP-модулей

Оба порта — `sfp-wan` и `sfp-lan`; модули читаются полной версией `ethtool`
(`ethtool-full` в образе). Примеры ниже — реальные дампы с платы: оптический
модуль в `sfp-wan` и пассивный DAC в `sfp-lan`.

```sh
ethtool -m sfp-wan     # EEPROM модуля + DOM (диагностика)
ethtool sfp-lan        # линк и скорость (10000/1000)
```

У **пассивного DAC** (`Connector: Copper pigtail`, `Transceiver type: Passive
Cable`) диагностики нет: `ethtool -m` покажет только EEPROM — вендора, PN, SN,
дату выпуска и длину кабеля, без температуры и мощностей. Это норма для
пассивного кабеля, а не сбой. В примерах серийные номера замаскированы:
`A0314…` (оптика) и `C2311…` (DAC).

### Что означают поля

| Поле | Смысл | Пример из `sfp-wan` |
|---|---|---|
| `Receiver signal average optical power` | главный показатель качества приёма — уровень света на входе; смотреть запас до `Laser rx power low warning threshold` | −3.88 dBm при пороге −12.00 dBm → запас ≈ 8 дБ |
| `Laser output power` | мощность передатчика | −2.00 dBm при warn-high +0.50 dBm |
| `Laser bias current` | ток лазера; растёт по мере старения модуля | 21.2 мА при warn 70 мА |
| `Module temperature` / `Module voltage` | тепловой режим и питание | 39 °C / 3.3136 В |
| `… high/low alarm`, `… warning` | авторитетный признак деградации; если все `Off` — модуль в норме | все 20 флагов `Off` |
| `Date code` | дата выпуска, формат ГГММДД | `190125` → январь 2019, модуль немолодой |
| `Vendor OUI` | `00:00:00` или `24:00:00` — незарегистрированный OUI (безымянный производитель); на работу не влияет, но говорит о качестве программирования EEPROM | `24:00:00`, вендор `FiberTrade` |

### BiDi-модули (WDM)

`FT-SFP+WDM-LR-10` с длиной волны **1330 нм** — это **одноволоконный BiDi**:
передача и приём идут по одному волокну на разных длинах волн. На другом конце
обязателен парный модуль с **обратной** длиной волны (1270 нм). Если поставить
с двух сторон одинаковые (обе 1330 нм), линка не будет. Признаки BiDi видны по
PN/названию (`WDM`, `BiDi`, `LR-10`) и по полю `Laser wavelength`.

### Типичные проблемы

- **Нет линка** — сначала `Connector` и `Transceiver type` (оптика LC или DAC),
  затем `Receiver signal average optical power` (нет света, обрыв, грязный или
  недожатый разъём), затем флаги.
- **RX ниже `low warning`** — деградация линии (изгиб, загрязнение, плохая
  сварка) или самого модуля.
- **TX выше `high warning`** — перегрузка приёмника на другой стороне: слишком
  мощный передатчик или короткая линия без аттенюатора.

Те же данные без консоли — в LuCI, «Статус → Обзор», блок SFP: температура,
напряжение, ток, RX/TX, тип модуля и состояние (`luci-app-sfp-status`).

## Чего в образе нет

- **Wi-Fi**: драйверов и пакетов Wi-Fi (`mt76`, `mac80211`) нет, беспроводных
  интерфейсов в системе нет. Модули `wpad-basic-mbedtls` и `hostapd-common`
  могут собираться (`=m`), но в образ не устанавливаются.
- **PoE/2.5G**: устройств `*-poe*`, пакетов Airoha/2.5G-PHY и PoE-скриптов нет.
- **Модем**: `modemdata`, `sms-tool`, `luci-app-modemdata`,
  `luci-app-sms-tool-js`, `luci-app-lite-watchdog`, `uqmi`/`umbim`/`mbim` — не
  входят.
- **UniFi, Docker, Tailscale, Zerotier** — ни образами, ни скриптами, ни
  пакетами.
- **MultiWAN** (`mwan3`), **DDNS** (`ddns-scripts`), **принт-сервер**
  (`p910nd`, `kmod-usb-printer`) — не входят.
- **VPN**: IPsec (`strongswan` с модулями, `swanmon`), PPTP/L2TP (`pptpd`,
  `xl2tpd`), WireGuard (`wireguard-tools`, `luci-proto-wireguard`) — не входят.
  **PPPoE для WAN при этом остаётся**: `ppp`, `ppp-mod-pppoe`, `kmod-pppoe`,
  `luci-proto-ppp`; также остаётся `relayd` (`luci-proto-relay`).
- **Дополнительные сервисы**: `adblock`, `minidlna` (DLNA), `omcproxy`
  (multicast-прокси), `attendedsysupgrade` (обновление «на устройстве»,
  `rpcd-mod-rpcsys`) — не входят.
- **Btrfs** — сознательное ограничение: системные разделы — **ext4**,
  оверлей — **F2FS**; из внешних ФС есть только `vfat`, `exfat` и `ntfs3` для
  USB-накопителей. На самой плате Btrfs-раздел ни создать (`btrfs-progs` нет),
  ни смонтировать (`kmod-fs-btrfs` нет).
- **Второй QoS-шейпер** (`qos-scripts`, `luci-app-qos`): QoS только через
  SQM/cake — один шейпер на систему.
- **Избыточные библиотеки и прошивки**: `ipset`, `libiio` и mDNS-цепочка
  варианта с D-Bus (`avahi-dbus-daemon`, `dbus`), кластер binutils/elfutils
  (`libdw`, `libbfd`, `libopcodes`, `libctf`), а также пакеты с прошивками PHY
  (`aqr10g-phy-firmware`, `as2xxxx-firmware`) — эти прошивки уже вкомпилированы
  в ядро через `CONFIG_EXTRA_FIRMWARE`.
- **BPI-R4 Pro 8X и BPI-R4 Lite**: образы собираются только для BPI-R4.

---

## Совместимость

- Плата: **Banana Pi BPI-R4** (MT7988A), ревизия 1.0/1.1, 4 или 8 ГБ DDR4.
- **4 и 8 ГБ — разные образы**: BL2 собирается отдельно под каждый объём (разные
  профили DDR4), установщик спрашивает объём RAM. Взаимозаменяемость не
  проверялась — берите образ строго под свою плату.
- Порты (по умолчанию в OpenWrt): LAN — `lan1`, `lan2`, `lan3`, `sfp-lan`;
  WAN — `wan`, `sfp-wan`. Два порта SFP+ (10G) годятся и в LAN, и в WAN.
- MAC-адрес WAN — MAC `eth0` + 1 (штатное правило target `filogic`).

> **Имя репозитория менять нельзя.** Установщики и workflow зашиты на имя
> `bpi-r4-deploy`: форк должен называться так же (`<ваш-логин>/bpi-r4-deploy`),
> иначе автозагрузка образов из релизов не найдёт файлы.

---

## Как это устроено

| Компонент | Роль в системе |
|---|---|
| MT7988A (4× Cortex-A73 — по документации Banana Pi) | CPU, ядро Linux 6.12, NAT/маршрутизация |
| Встроенный коммутатор MT7530 (DSA) | порты `lan1`–`lan3` и `wan` (1G), VLAN, мост `br-lan` |
| Два SFP+ (USXGMII) | `sfp-lan` и `sfp-wan`: 10G или 1G модули, медь или оптика |
| NVMe (PCIe) | система и раздел данных `/data` |
| eMMC (8 ГБ по документации платы) / SPI-NAND 128 МиБ | альтернативные носители системы; NAND — система-установщик |
| USB 3.0 Type-A | `kmod-usb3` в образе; фактическое состояние порта не проверено |

Корневая система одна и та же для SD, eMMC, NAND и NVMe в пределах своего объёма
RAM; носитель выбирается при загрузке (DIP/SW3 и окружение U-Boot), а раскладку
создают установщики.

---

## DIP-переключатели SW3

Положение переключателя **SW3** (два переключателя, A и B) выбирает носитель, с
которого стартует плата:

| Носитель | SW3-A | SW3-B |
|---|---|---|
| microSD | 1 | 1 |
| NAND (система-установщик) | 0 | 1 |
| eMMC | 1 | 0 |
| NVMe | 0 | 1 (как NAND) |

- **NVMe выбирается не переключателем, а окружением U-Boot.** `install-nvme.sh`
  из NAND-системы выполняет `fw_setenv nvme_boot 1`; U-Boot NAND-образа проверяет
  только **наличие** переменной `nvme_boot` (`env exists nvme_boot`) и грузит
  `/bpi-r4.itb` с первого раздела NVMe. Поэтому после установки на NVMe DIP
  остаётся в положении NAND (A=0, B=1) — переключать его для загрузки с NVMe не
  нужно.
- Позиции A/B — из установщиков (`install-nand.sh`, `install-emmc.sh`). В
  device tree переключатель не описан: носитель определяется bootstrap-пинами
  SoC при сбросе, а не узлом DTS.

---

## Установка из релизов

Установщики сами скачивают образы с GitHub, нужен интернет на WAN-порту.

Объём загрузки: eMMC-образ 91 226 116 Б (87,0 МиБ, 91,2 МБ); для NVMe — ядро
24 117 850 Б (23,0 МиБ) плюс компактная GPT-заготовка `nvme-img.bin` 17 408 Б,
итого 24 135 258 Б (23,0 МиБ). Строки в установщиках (`~91 MB download` в
`install-emmc.sh` и `~585 MB download: itb + image` в `install-nvme.sh`) —
оценки сверху, а не размеры файлов; оценка `~585 MB` осталась от прежнего
полного образа (535 МиБ) и теперь сильно завышена. Точные размеры — в разделе
[Что собирается](#что-собирается).

1. Скачать SD-образ под свой объём RAM (`…-sdcard.img.gz` / `…-8gb-sdcard.img.gz`)
   из релиза и записать на microSD (Balena Etcher или `dd`).
2. Вставить карту, поставить **SW3 A=1, B=1** (SD), включить плату.
3. Подключиться: `ssh root@192.168.1.1` (пароль пустой — задайте свой: `passwd`).
4. `/root/install-dir/install-nand.sh` — выбрать объём RAM, источник «1» (GitHub).
5. Выключить, поставить **SW3 A=0, B=1** (NAND), включить.
6. Из NAND-системы: `/root/install-dir/install-nvme.sh` (или `install-emmc.sh`) —
   выбрать объём RAM, источник «1» (GitHub).
7. Плата перезагрузится в установленную систему. Для NVMe DIP остаётся NAND.

> Если нужны и eMMC, и NVMe — сначала `install-emmc.sh`, потом `install-nvme.sh`:
> после установки на NVMe плата всегда грузится с NVMe.

---

## Установка вручную (локально)

Все образы можно передать вручную через `/tmp` — установщики умеют брать файлы
оттуда (пункт «2» в выборе источника). Интернет на плате при этом не нужен.

### Шаг 0. Собрать образы

```sh
git clone <URL репозитория> bpi-r4-deploy
cd bpi-r4-deploy
./build.sh bpi-r4 wired          # полный сброс деревьев + сборка (нужен Linux)
```

Образы появятся в `openwrt/bin/targets/mediatek/filogic/`. Имена для 4 ГБ:

```
openwrt-mediatek-filogic-bananapi_bpi-r4-sdcard.img.gz
openwrt-mediatek-filogic-bananapi_bpi-r4-nand-snand-img.bin
openwrt-mediatek-filogic-bananapi_bpi-r4-emmc-img.bin
openwrt-mediatek-filogic-bananapi_bpi-r4-nvme-img.bin
openwrt-mediatek-filogic-bananapi_bpi-r4-squashfs-sysupgrade.itb   # это и есть bpi-r4.itb
```

Для 8 ГБ — те же имена с `-8gb` (`…-bananapi_bpi-r4-8gb-sdcard.img.gz`,
`…-8gb-emmc-img.bin`, `…-8gb-nvme-img.bin`) и `…-nand-8gb-snand-img.bin`.

### Шаг 1. SD-карта

Записать SD-образ (проверьте имя устройства — `dd` стирает диск без вопросов):

```sh
gzip -dc openwrt-mediatek-filogic-bananapi_bpi-r4-sdcard.img.gz \
  | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

Вставить карту, **SW3 A=1, B=1**, включить, подключиться: `ssh root@192.168.1.1`.

На карте большего размера, чем образ, первая загрузка сама расширяет систему:
preinit-хук `19-expand-fit-rootfs` (только для SD — eMMC, NVMe и NAND он не
трогает) продлевает раздел `production` до конца карты и перезагружает плату
(`reboot -f`), а на следующей загрузке растягивает оверлей F2FS
(`resize.f2fs`); дальше хук — no-op. FIT и разделы до `production` не
меняются.

### Шаг 2. Система-установщик в NAND

```sh
scp openwrt-mediatek-filogic-bananapi_bpi-r4-nand-snand-img.bin root@192.168.1.1:/tmp/
ssh root@192.168.1.1
/root/install-dir/install-nand.sh     # объём RAM → «2» (локальный файл из /tmp)
```

Для 8 ГБ — файл `…-nand-8gb-snand-img.bin`. После записи: выключить,
**SW3 A=0, B=1** (NAND), включить, снова `ssh root@192.168.1.1`.

### Шаг 3. eMMC или NVMe из NAND-системы

NVMe — нужны два файла (ядро и образ раскладки):

```sh
scp openwrt-mediatek-filogic-bananapi_bpi-r4-squashfs-sysupgrade.itb root@192.168.1.1:/tmp/bpi-r4.itb
scp openwrt-mediatek-filogic-bananapi_bpi-r4-nvme-img.bin root@192.168.1.1:/tmp/
ssh root@192.168.1.1
/root/install-dir/install-nvme.sh     # объём RAM → «2» (локальные файлы), затем YES
```

Установщик проверяет NVMe, стирает диск, пишет GPT-заготовку `nvme-img.bin`,
пересоздаёт p1/p2 по фактическому размеру диска, создаёт p3 (`data`), копирует
`bpi-r4.itb` в p1, включает `nvme_boot` и перезагружает плату. Размер диска
проверяется до стирания: если места меньше, чем нужно для раскладки, установщик
остановится и ничего не запишет.

eMMC — нужен один файл:

```sh
scp openwrt-mediatek-filogic-bananapi_bpi-r4-emmc-img.bin root@192.168.1.1:/tmp/
ssh root@192.168.1.1
/root/install-dir/install-emmc.sh     # объём RAM → «2», затем YES
```

После установки: выключить, **SW3 A=1, B=0** (eMMC), включить.

> Установщики работают только из нужной системы: `install-nand.sh` — с SD или
> eMMC (не из NAND), `install-emmc.sh`/`install-nvme.sh` — только из NAND. eMMC
> делит контроллер с SD, поэтому eMMC нельзя писать, загрузившись с SD.

---

## Обновление (sysupgrade)

Обновление — файлом `bpi-r4.itb` из релиза (или собранным
`…-squashfs-sysupgrade.itb`):

- LuCI → System → Backup / Flash Firmware → Flash image, или
- по SSH: `sysupgrade /tmp/bpi-r4.itb`.

| Где установлено | Настройки | Данные |
|---|---|---|
| SD, eMMC | сохраняются штатным sysupgrade | — |
| NAND | **не сохраняются**: `snand-img.bin` — система-установщик (тома `fip` ~1,2 МиБ и `fit` ~24 МиБ (23,75 МиБ), раздела `rootfs_data` нет), при перезаписи NAND настройки теряются | — |
| NVMe | **могут не сохраниться** — оверлей на p2 перезаписывается; надёжный путь — архив в `data` (см. ниже) | раздел `data` (p3) не трогается |

NAND здесь — только система-установщик: с неё ставятся eMMC и NVMe, а постоянная
работа идёт с eMMC или NVMe (SD — для установки и восстановления). Настройки
NAND-системы живут в оверлее FIT и при перезаписи `snand-img.bin` пропадают. На
железе не проверено.

На NVMe обновление пишет только ядро в p1 и rootfs в p2 (см. `fit.sh`,
`nvme_do_upgrade`); раздел `data` (p3) не перезаписывается. Устройство NVMe
`fit.sh` определяет динамически — по PCIe-контроллеру из `chosen/rootdisk` и
sysfs (с запасным поиском NVMe с p1/p2), без жёсткой привязки к `/dev/nvme0n1`.
Переносить настройки
OpenWrt на NVMe не умеет: `platform_copy_config()` для BPI-R4 копирует архив
только при установке на eMMC, поэтому архив настроек остаётся в `/tmp` (RAM) и
теряется при перезагрузке.

Практически оверлей на p2 при обновлении **может уцелеть** (если размер FIT не
изменился), и тогда настройки и пароль root сохраняются сами — так и вышло на
проверочном обновлении. Полагаться на это нельзя, поэтому надёжный путь такой:

```sh
# на роутере: архив настроек кладём в раздел data (p3) и просим восстановить
tar czf /data/etc-backup.tgz /etc/config /etc/shadow /etc/dropbear
touch /data/.restore-requested

sysupgrade -n /tmp/bpi-r4.itb
```

Скрипт `97-restore-config` при первой загрузке сам смонтирует раздел по метке
`data`, распакует архив в `/`, вернув `/etc/config` и пароль root, и удалит и
архив, и маркер — восстановление строго однократное. Маркер нужен, чтобы старый
архив не затирал свежие настройки в последующие загрузки.

Без архива система поднимется с умолчаниями (`192.168.1.1`); пароль root
пустой, и SSH пускает без пароля (dropbear в OpenWrt пропатчен на пустой пароль
root). Сразу задайте свой пароль: `passwd` по SSH или LuCI
(`http://192.168.1.1:8888`).

> **Не запускайте `install-nvme.sh` / `install-emmc.sh` для обновления** — это
> установщики, они стирают диск целиком, включая раздел данных.

---

## Раскладка NVMe

`install-nvme.sh` создаёт три раздела:

| Раздел | Размер | Назначение |
|---|---|---|
| p1 `boot` | 256 МиБ | ядро: `bpi-r4.itb` (ext4) |
| p2 `production` | до 16 ГиБ | raw FIT + оверлей f2fs (`rootfs_data`) — корень системы |
| p3 `data` | остаток диска | ext4 с меткой `data`, монтируется в `/data` |

Размер p2 считается от фактического размера диска: на диске 16 ГБ это ~12 ГиБ
(под `data` остаётся ~2 ГиБ), на диске от 20 ГиБ — ровно 16 ГиБ. Минимум для
установки — около 4 ГиБ: 256 МиБ boot + 1 ГиБ production + 2 ГиБ data.

`/data` подключается на первой загрузке скриптом `/etc/uci-defaults/96-data-mount`
(по метке `data`, только если раздел есть — на SD/eMMC/NAND это тихий no-op).

При установке на eMMC раздел `production` растягивается на весь eMMC
установщиком, а оверлей f2fs заполняет его при первой загрузке. На SD-карте
раздел `production` расширяется автоматически при первой загрузке (см.
[Шаг 1. SD-карта](#шаг-1-sd-карта)).

---

## Восстановление

- **Плата не грузится с NVMe/eMMC**: выключить, поставить **SW3 A=1, B=1** (SD),
  вставить SD-карту с образом — она грузится независимо от NVMe/eMMC (логика
  `nvme_boot` есть только в окружении U-Boot NAND-образа). С SD-системы заново
  записать NAND (`install-nand.sh`), затем eMMC/NVMe. На железе не проверялось.
- **NAND-система испорчена**: так же с SD перезаписать NAND (`install-nand.sh`).
- **На тестовой плате UART не подключён** — все логи только по SSH: `dmesg`,
  `logread`. Если система не поднимается совсем, остаётся SD как единственный
  путь входа.

---

## Сборка

Требования: Linux (Ubuntu 22.04+), пакеты из официальной инструкции OpenWrt
(install-buildsystem), **не меньше 60 ГБ свободного места** и **`ccache`** — без
него `build.sh` падает. Диск: `openwrt/` ≈ 29 ГБ, `openwrt/dl/` ≈ 1.4 ГБ, плюс
отдельный каталог ccache (`CCACHE_DIR`, по умолчанию `$HOME/.ccache`) с лимитом
`CCACHE_MAXSIZE` — **20 ГиБ** (10 ГиБ не хватало на два варианта; лимит
настраивается).

```sh
git clone <URL репозитория> bpi-r4-deploy
cd bpi-r4-deploy
./build.sh bpi-r4 wired          # полный сброс openwrt/ и mtk-openwrt-feeds/ + сборка
./build.sh bpi-r4 wired --inc    # инкрементально: деревья не сбрасываются
```

- Ветка одна — `main`.
- Все четыре устройства BPI-R4 в `wired.config` (`bananapi_bpi-r4`, `-8gb`,
  `-nand`, `-nand-8gb`) обязательны: пакет U-Boot выбирается по включённому
  устройству 4 ГБ, а FIP общий для всех вариантов, включая 8 ГБ.
- Ревизии OpenWrt и MTK-фида берутся из `pins.conf`; переменная окружения с тем
  же именем имеет приоритет (`MTK_COMMIT=<sha> ./build.sh …`), но такая сборка
  уже не считается проверенной.
- Без `--inc` деревья `openwrt/` и `mtk-openwrt-feeds/` сбрасываются
  (`git reset --hard` + `git clean -dffx`); сохраняется только `openwrt/dl/`.
- С `--inc` дерево не трогается, пока его HEAD совпадает с пином; при смене пина
  оно всё равно сбрасывается полностью (это пишется в лог).
- Если при `--inc` входные данные не менялись (наши файлы, HEAD деревьев, набор
  фидов) и образы на месте, сборка ничего не делает: печатает «нечего делать»,
  стадии пропускаются, код возврата 0. Принудительно — удалить
  `openwrt/tmp/.build-state/fingerprint` или запустить без `--inc`.
- `ccache` включён (`CCACHE_DIR=$HOME/.ccache`, `CCACHE_MAXSIZE=20G`). Если
  `$HOME` недоступен на запись, кэш переносится в служебный каталог внутри
  репозитория (он исключён из git); фактические значения `build.sh` печатает в
  лог при старте.
- Параллелизм — все ядра: `JOBS=$(nproc)`, MTK autobuild считает
  `-j$((nproc+1))`, поэтому `build.sh` экспортирует `OMP_NUM_THREADS=JOBS-1` и
  получает ровно `-jJOBS`. `JOBS` можно понизить окружением:
  `JOBS=20 ./build.sh bpi-r4 wired`.
- `FAKEROOTDONTTRYCHOWN=1` выставляет `build.sh`: в окружении без capabilities
  (WSL2, песочница) иначе `apk` падает на «failed to preserve …: owner».
- Время: чистая сборка ≈ 76 мин, инкрементальная (`--inc`) ≈ 23 мин.
- Логи: `build.sh` печатает путь к файлу лога при старте и держит рядом ссылку
  `build-latest.log`.
- Готовые образы: `openwrt/bin/targets/mediatek/filogic/`.

Точечная пересборка в готовом дереве:

```sh
cd openwrt
make target/linux/clean && make target/linux/compile     # target-патчи
make package/<имя>/clean && make package/<имя>/compile   # один пакет
make -j$(nproc)                                          # дособрать всё
```

---

## Публикация релизов

Сборка и публикация — GitHub Actions, workflow
`.github/workflows/build-bpi-r4-deploy.yml` (один, только `wired`):

1. Форк на GitHub. **Имя репозитория — `bpi-r4-deploy`.**
2. Settings → Actions → General → Workflow permissions = **Read and write**.
3. Actions → *Build BPI-R4 Deploy* → Run workflow (ветка `main`):
   - `publish` выключен — в артефакт workflow попадают только `*.itb`, SD-образ
     (`openwrt-*-sdcard.img.gz`) и `config.buildinfo` обоих объёмов (быстрая
     проверка, хранится 14 дней);
   - `publish` включён — создаются/заменяются релизы `release-4gb-wired` и
     `release-8gb-wired`, и в них лежит полный набор (`rel-4gb/*`, `rel-8gb/*`):
     `bpi-r4.itb`, `sdcard.img.gz`, `emmc-img.bin`, `nvme-img.bin`,
     `nand-snand-img.bin`, `sha256sums`, `config.buildinfo`.
4. `openwrt_commit` / `mtk_commit` можно переопределить для пробной сборки; пустые
   значения — пины из `pins.conf`.

Workflow проверяет, что U-Boot в eMMC-образе грузит конфигурацию
`config-mt7988a-bananapi-bpi-r4`, а в NAND-образе есть `boot_nvme`; при
несовпадении сборка падает до публикации.

---

## Структура репозитория

| Путь | Что там |
|---|---|
| `pins.conf` | единственный источник ревизий апстрима (OpenWrt + MTK-фид) |
| `build.sh` | сборка: сброс/инкремент, патчи, конфиг, логи, ccache |
| `scripts/common.sh` | шаги сборки, общие для всех плат |
| `common/` | общие патчи (ядро, target, U-Boot), файлы образа |
| `boards/bpi-r4/` | патчи платы, `filogic.mk`, Makefile TF-A, `files/` (uci-defaults, установщики), `configs/wired.config` |
| `.github/workflows/build-bpi-r4-deploy.yml` | сборка и публикация релизов |
| [`LINKS.md`](LINKS.md) | внешние ссылки: апстримы, документация OpenWrt и платы, релизы, инструменты |
| [`RTL8261BE-10G-SFP.md`](RTL8261BE-10G-SFP.md) | медные SFP+ 10G модули на RTL8261BE: патчи и результаты тестов |

Где что менять:

| Задача | Файл |
|---|---|
| пакеты в образе | `boards/bpi-r4/configs/wired.config` (`CONFIG_PACKAGE_…=y`) |
| файл в образе | `boards/bpi-r4/files/` (зеркало `/`) или `common/files/` |
| настройка при первой загрузке | `boards/bpi-r4/files/etc/uci-defaults/` |
| описание железа (порты, LED) | `boards/bpi-r4/patches/target/`, `boards/bpi-r4/files/etc/init.d/` |
| патч ядра | `common/patches/kernel/` или `boards/bpi-r4/patches/…` |
| ревизии апстрима | `pins.conf` (OpenWrt и MTK-фид двигаются только парой) |

---

## Известные поведения и ограничения

- **Первая загрузка NAND.** U-Boot может напечатать `UBI: Bad EC magic in block
  XXXX` — это инициализация NAND, на следующих загрузках сообщений нет (по опыту
  апстрима; на железе не перепроверялось).
- **Время загрузки не измерялось** — ни для SD, ни для NAND/eMMC/NVMe. Цифры из
  апстрима (около минуты до SSH/LuCI) получены на его образах и здесь не
  подтверждены.
- **USB-A**: в образе есть `kmod-usb3` и `usbutils`, отдельного фикса питания
  USB-порта нет. Фактическое состояние порта на железе **не проверено**.
- **SMART в `install-nvme.sh`.** Установщик проверяет здоровье диска через
  `smartctl`; пакет `smartmontools` входит в образ. Если `smartctl` почему-то
  недоступен, проверка пропускается с предупреждением «Could not read SMART
  data» — установка продолжится.
- **NVMe и `fw_setenv`.** В `uboot-envtools` для `mediatek_filogic` нет ветки
  `nvme` для `bananapi,bpi-r4`, поэтому при загрузке с NVMe `/etc/fw_env.config`
  создаёт board-скрипт `boards/bpi-r4/files/etc/uci-defaults/31-ubootenv-nvme`:
  только при отсутствии `/etc/fw_env.config` и `CI_METHOD=nvme` он
  присоединяет UBI на SPI-NAND (`ubiattach`, без `ubiformat`) и прописывает
  тома `ubootenv`/`ubootenv2`. На железе это исправление **не проверялось**.
  Штатный `sysupgrade` на NVMe использует собственные функции `fit.sh`
  (`nvme_do_upgrade`), а не окружение U-Boot.
- **Ревизия 1.0**: по данным апстрима некоторые NVMe-диски тянут шину I2C и
  отключают SFP-порты; в ревизии 1.2+ исправлено. Для новых сборок
  рекомендуется 8 ГБ ревизии 1.2+.
- **SFP+ 10G**: медь работает через модули RTL8261BE/OEM SFP-10G-T с патчами
  `999-sfp-11`/`999-sfp-22`; подробности и ограничения — в
  [`RTL8261BE-10G-SFP.md`](RTL8261BE-10G-SFP.md).
- **GitHub Actions**: если сборка упала на нехватке места, перезапустите
  workflow — раннер с достаточным диском обычно доступен.

---

## Проверка после установки

Минимум, который стоит прогнать после первой загрузки:

```sh
ubus call system board            # модель, ядро, RAM
free -m                           # объём RAM совпадает с образом
ip -br link; ip -br addr          # lan1..lan3, wan, sfp-lan, sfp-wan
dmesg | grep -iE 'sfp|nvme|error|fail'
logread | grep -iE 'error|fail'
df -h / /data                     # /data есть только при установке на NVMe
ethtool <sfp-iface>               # скорость линка 10000/1000
iperf3 -s                         # и проверить с другой машины в обе стороны
lsusb; lspci                      # USB-A и NVMe видны
```

---

## Отчёты об ошибках

Issues в этом репозитории отключены. Пишите в issues апстрима
`woziwrt/bpi-r4-deploy`: с платой и её объёмом RAM, образом/релизом, носителем
(SD/NAND/eMMC/NVMe), что делали и что получили, а также `dmesg` и `logread`
(на тестовой плате UART не подключён).
