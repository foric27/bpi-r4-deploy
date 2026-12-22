# luci-app-fan для BPI-R4

Пакет LuCI для телеметрии штатного `pwm-fan` Banana Pi BPI-R4 (MT7988A) и
явного ручного управления скважностью ШИМ.

Перенесён из `MedyMa/luci-app`, каталог
`Luci-app/luci-app-fan` (ветка `main`, коммит
`93a69be27b4c8b0806c5c7dbd28e7e957bed3e6d`), лицензия Apache-2.0. Изменения
для bpi-r4-deploy перечислены в шапке `Makefile`; интерфейс переведён на
русский (`po/ru`), китайская локаль удалена.

## Режимы

- **monitor** (по умолчанию) — только чтение: температура зоны `cpu_thermal`,
  текущая скважность `pwm1`, состояние cooling device ядра, политика
  терморегулятора. Ни одного `echo` в sysfs.
- **manual** — включает запись `manual_pwm` (0–100 %) в `pwm1` при сохранении
  конфигурации или загрузке. Это осознанное переопределение ядра: следующий
  переход trip-точки может вернуть ШИМ ядра, а остановка сервиса оставляет
  последнюю ручную скважность (fail-safe).

## Как устроен вентилятор на BPI-R4

DTS (OpenWrt, ядро 6.12.119, `arch/arm64/boot/dts/mediatek/mt7988a-bananapi-bpi-r4.dtsi`):

```
fan: pwm-fan {
	compatible = "pwm-fan";
	/* cooling level (0, 1, 2, 3) : (0% duty, 30% duty, 50% duty, 100% duty) */
	cooling-levels = <0 80 128 255>;
	#cooling-cells = <2>;
	pwms = <&pwm 0 50000>;   /* канал PWM 0, период 50 мкс (20 кГц) */
	status = "okay";
};
```

Термозона `cpu_thermal` задаёт `cooling-maps`: 40 °C → уровень 1 (80),
85 °C → уровень 2 (128), 115 °C → уровень 3 (255). Драйвер `pwm-fan`
регистрирует hwmon с именем `pwmfan` (`pwm1`, `pwm1_enable`) и cooling device
с типом `pwm-fan` (`cur_state`, `max_state`). Тахометра в DTS нет, поэтому
`fan*_input` в sysfs отсутствует, и фактические обороты не измеряются. Если
`fan*_input` всё же появится, rpcd возьмёт измеренное значение; без тахометра
обороты оцениваются по текущей скважности `pwm1` и настройке `max_rpm`
(по умолчанию 3000 об/мин) и показываются в UI со знаком «≈».

## Файлы

- `htdocs/luci-static/resources/view/fan.js` — страница (Status → Fan Control);
- `root/usr/libexec/fan-control` — чтение sysfs и единственная запись `pwm1`
  (только при `mode=manual`);
- `root/usr/libexec/rpcd/luci.fan` — методы `getStatus` (чтение sysfs/UCI и
  оценка оборотов по `pwm_raw`/`max_rpm`) и `apply` (сохранение `mode`,
  `manual_pwm`, `max_rpm` и применение ШИМ только в `manual`);
- `root/etc/config/luci-fan` — UCI-конфигурация (`mode`, `manual_pwm`,
  `poll_interval`, `max_rpm`);
- `root/etc/init.d/luci-fan` — разовое применение manual при старте/смене
  конфигурации; сервис включается, но `start()` сразу выходит (no-op), если
  `mode != manual`;
- `root/etc/uci-defaults/luci-fan` — начальные безопасные значения UCI
  (`mode=monitor`) и включение сервиса;
- `po/ru/fan.po` — русский перевод.

## Сборка

Пакет кладётся в дерево сборки как `package/luci-app-fan` (интеграция —
`common/packages/*`), в конфигурации образа нужен
`CONFIG_PACKAGE_luci-app-fan=y`. Зависимости: `luci-base` (он приносит `rpcd`;
`ubus` и `ubusd` уже нужны базовой системе). `coreutils-stat` и `jsonfilter`
пакетом не используются.
