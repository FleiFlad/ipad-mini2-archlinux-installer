# Драйверы iPad mini 2 Wi-Fi (iPad4,4 / j85ap): точные инструкции

Этот документ описывает, **какие драйверы и прошивки отвечают за железо**, в каком порядке они должны загружаться, как проверить каждый узел и что делать, если он не работает. Почти все проблемы на устройстве связаны не с установщиком, а с порядком инициализации драйверов, параметрами модулей, прошивками в `/lib/firmware` или DTB.

> Все команды ниже выполняются **на iPad по SSH** (`root@172.16.42.1`, пароль по умолчанию `1234`) или через консоль. Для изменения модулей/DTB нужны исходники ядра (в репозитории их нет, см. раздел 12).

## 1. Общая картина

- Ядро: `Image.gz` + `s5l8960x-j85.dtb` из `kernel/`, версия `7.4.0+` (OrchardLinux/HoolockLinux + патчи проекта).
- Драйверы — часть ядра: часть встроена (`=y`), часть собрана модулями (`=m`). Модули лежат в `/lib/modules/$(uname -r)` внутри `payload/rootfs.tar.gz`.
- Прошивки драйверов лежат в `/lib/firmware/apple/` и `/lib/firmware/brcm/` (входят в `rootfs.tar.gz`, не в git).
- Конфиги и юниты — в `system/` репозитория; они уже применены в rootfs.
- **Порядок загрузки важен**: USB keepalive → Wi-Fi (`apple_a7_wlan` → `brcmfmac`) → NetworkManager; GPU/камера/дисплей — через `modules-load.d` и DTB.

Быстрая диагностика:

```bash
uname -r
lsmod | sort
cat /proc/cmdline
ls -l /lib/firmware/apple /lib/firmware/brcm
cat /etc/modules-load.d/*.conf /etc/modprobe.d/*.conf 2>/dev/null
dmesg | grep -iE 'apple|brcm|powervr|adbe|z2|cs42|t8010|oscar|hci|usb|dwc|gadget' | head -100
systemctl --failed
```

Ключевой принцип: **не переустанавливайте систему, пока не проверили**, загружен ли модуль, найден ли файл прошивки и в правильном ли порядке запущены сервисы. Большинство ошибок видны в `dmesg` и `/sys/module/.../parameters`.

---

## 2. Wi-Fi Broadcom BCM43241 по HSIC

### 2.1. Что участвует

| Компонент | Где | Назначение |
|---|---|---|
| `apple_a7_wlan` | `drivers/usb/host/apple-a7-wlan.c` (модуль) | Инициализирует HSIC/EHCI-контроллер и «будит» Wi-Fi радиомодуль BCM43241 |
| `brcmfmac` (+ `brcmfmac_wcc`, `brcmutil`, `cfg80211`) | `drivers/net/wireless/broadcom/brcm80211/brcmfmac/` | Драйвер Wi-Fi; `hsic_bind=1` разрешает привязку HSIC-устройства |
| Прошивка Wi-Fi | `/lib/firmware/brcm/brcmfmac43241-j85-usb.bin` (и `.murata.bin`) | Прошивка радиомодуля; для `brcmfmac` также нужны `brcmfmac43241-j85-usb.*` |
| Прошивка Bluetooth | `/lib/firmware/brcm/BCM.apple,j85.hcd`, `BCM.apple,j85-MUR.hcd` | Используется `hci_uart`/`btbcm` |
| `apple-a7-wifi.service` | `system/etc/systemd/system/apple-a7-wifi.service` | Запускает `/usr/local/sbin/a7-wifi-up.sh` |
| `ipad-usb-keepalive.service` | `system/etc/systemd/system/ipad-usb-keepalive.service` | Отключает autosuspend USB **до** инициализации Wi-Fi |
| `brcmfmac-hsic.conf` | `system/etc/modprobe.d/brcmfmac-hsic.conf` | `options brcmfmac hsic_bind=1` |
| NetworkManager | systemd | Управляет `wlan0`; `usb0` намеренно unmanaged |

### 2.2. Правильный порядок инициализации

1. `systemd-modules-load.service` (если модули перечислены в `modules-load.d`).
2. `ipad-usb-keepalive.service`: `echo on > .../20c100000.usbdev/power/control`, `autosuspend=-1` для всех USB-устройств.
3. `apple-a7-wifi.service` → `/usr/local/sbin/a7-wifi-up.sh`:
   - `modprobe apple_a7_wlan confirm_native=1 keep_active=1`;
   - ждёт `session_active=Y` в `/sys/module/apple_a7_wlan/parameters/session_active`;
   - `echo 1 > /sys/module/brcmfmac/parameters/hsic_bind`;
   - ищет USB-устройство `0a5c:bd1c` или `0a5c:bd21`;
   - привязывает его к `brcmfmac`: `echo "$dev:1.0" > /sys/bus/usb/drivers/brcmfmac/bind`.
4. NetworkManager поднимает `wlan0`.

Юнит `apple-a7-wifi.service` имеет `Before=NetworkManager.service`, а `ipad-usb-keepalive.service` — `Before=apple-a7-wifi.service`. **Не меняйте этот порядок** без проверки на устройстве.

### 2.3. Ручной запуск и проверка

```bash
systemctl status apple-a7-wifi ipad-usb-keepalive NetworkManager --no-pager
cat /sys/module/apple_a7_wlan/parameters/status
cat /sys/module/apple_a7_wlan/parameters/session_active
cat /sys/module/brcmfmac/parameters/hsic_bind
lsmod | grep -E 'apple_a7_wlan|brcmfmac|cfg80211'
ip -br addr
nmcli device status
rfkill list
dmesg | grep -iE 'apple_a7_wlan|brcmfmac|hsic|ehci|BCM4324' | tail -50
```

Ожидаемые строки в `dmesg`:

```text
brcmfmac: brcmf_fw_alloc_request: using brcm/brcmfmac43241-j85-usb for chip BCM4324/6
usbcore: registered new interface driver brcmfmac
brcmfmac: brcm_usb_probe_phase2: firmware started, resetting the HSIC bus
brcmfmac: brcmf_c_preinit_dcmds: Firmware: BCM4324/1 ...
```

Если `apple-a7-wifi.service` упал, запустите вручную и смотрите вывод:

```bash
systemctl restart apple-a7-wifi
journalctl -u apple-a7-wifi -b --no-pager
# или напрямую:
/usr/local/sbin/a7-wifi-up.sh; echo rc=$?
```

Если модуль уже загружен, но `session_active != Y`:

```bash
rmmod brcmfmac brcmfmac_wcc brcmutil cfg80211 2>/dev/null || true
rmmod apple_a7_wlan 2>/dev/null || true
/usr/local/sbin/a7-wifi-up.sh
```

### 2.4. Типовые ошибки Wi-Fi

| Симптом | Причина | Решение |
|---|---|---|
| `transport refused: ... result=...` в логе `a7-wifi:` | `apple_a7_wlan` не смог инициализировать радио | Проверьте `status`/`result`; перезагрузите iPad холодной загрузкой через DFU; проверьте, что `keep_active=1` и `confirm_native=1` |
| `radio did not enumerate` | HSIC-устройство не появилось в `/sys/bus/usb/devices` как `0a5c:bd1c/bd21` | Проверьте `ipad-usb-keepalive.service` (autosuspend должен быть выключен), `dmesg | grep -i hsic`; не запускайте Wi-Fi до keepalive |
| `brcmfmac` загружен, но `wlan0` нет | Не сработал `bind` или прошивка не найдена | `ls -l /lib/firmware/brcm/brcmfmac43241-j85-usb*`; `dmesg | grep brcmfmac`; вручную привяжите `echo "$dev:1.0" > /sys/bus/usb/drivers/brcmfmac/bind` |
| `Direct firmware load ... failed` | В rootfs нет файла прошивки | Проверьте `/lib/firmware/brcm/`; пересоберите rootfs/payload (раздел 12) |
| `no clm_blob available (err=-2)` / `no txcap_blob available` | Отсутствуют необязательные CLM/TXCAP блобы | **Не ошибка**: Wi-Fi работает, но доступны не все каналы/регионы |
| `wlan0` есть, но нет подключения | Нет Wi-Fi-профиля (в образе их нет) или `rfkill` | Подключитесь через `nm-applet`/`nmcli device wifi connect ...`; проверьте `rfkill unblock wifi` |
| Wi-Fi отваливается после простоя | Энергосбережение/autosuspend | Проверьте `ipad-usb-keepalive`; `iw dev wlan0 set power_save off` как временная мера |

> **Важно:** Wi-Fi-профили и пароли никогда не входят в образ. В `payload/overlay.tar.gz` есть только `usb0.nmconnection` (USB-сеть).

### 2.5. Если нужно пересобрать драйвер

Исходники: `drivers/usb/host/apple-a7-wlan.c` (OrchardLinux/HoolockLinux tree). Конфиг: `CONFIG_APPLE_A7_WLAN=m`, `CONFIG_BRCMFMAC=m`, `CONFIG_BRCMFMAC_USB=y`, `CONFIG_BT_HCIUART=m`, `CONFIG_BT_HCIUART_BCM=y`. После сборки положите `apple-a7-wlan.ko` в `/lib/modules/$(uname -r)/kernel/drivers/usb/host/`, выполните `depmod -a` и перезагрузитесь. Для DTB-изменений (узлы EHCI/HSIC) нужна холодная загрузка через DFU.

---

## 3. GPU PowerVR (A7, серия Rogue)

### 3.1. Что участвует

- Модуль `powervr`, загружается из `/etc/modules-load.d/powervr.conf`.
- Параметры в `/etc/modprobe.d/powervr.conf`:
  ```text
  options powervr exp_hw_support=1 apple_perf_state=3
  ```
- Прошивки: `/lib/firmware/apple/gfx-s5l8960x.bin` и `gfx-s5l8960x-border.bin` (+ `isp-*`, если используется ISP).
- DTB-узел `gpu@201000000` (`apple,s5l8960x-gpu`).
- DRM-устройства:
  - `/dev/dri/card0` + `/dev/dri/renderD128` — GPU PowerVR;
  - `/dev/dri/card1` — дисплей `adbe-h4` (framebuffer/display).
- Xorg использует **`/dev/dri/card1`** через `modesetting` + `glamor` (см. `system/etc/X11/xorg.conf.d/20-modesetting.conf`); OpenGL идёт через Mesa/Zink.

### 3.2. Проверка

```bash
lsmod | grep -E 'powervr|drm|gpu_sched'
cat /sys/module/powervr/parameters/apple_perf_state
cat /sys/module/powervr/parameters/exp_hw_support
ls -l /dev/dri
cat /sys/class/drm/version
dmesg | grep -iE 'powervr|adbe|drm' | tail -40
# из X-сессии пользователя:
DISPLAY=:0 XAUTHORITY=/home/user/.Xauthority glxinfo -B
```

Ожидаемые строки:

```text
powervr 201000000.gpu: fixed GPU start state 3 from the OPP table
powervr 201000000.gpu: A7 GPU: CORE_REVISION 0x00014600 CORE_ID 0x011b0403
powervr 201000000.gpu: [drm] Running on unsupported hardware; you may encounter bugs!
[drm] Initialized powervr 1.0.0 for 201000000.gpu on minor 0
```

Сообщение `Running on unsupported hardware; you may encounter bugs!` — **ожидаемое** для A7 и не является сбоем. `glxgears` на реальном устройстве показывал ~200 FPS.

### 3.3. Типовые ошибки GPU

| Симптом | Причина | Решение |
|---|---|---|
| Нет `/dev/dri/card0` и `renderD128` | Не загружен `powervr` или нет прошивки | `modprobe powervr exp_hw_support=1 apple_perf_state=3`; проверьте `/lib/firmware/apple/gfx-s5l8960x*.bin` |
| `Direct firmware load for apple/gfx-s5l8960x.bin failed` | В rootfs нет прошивки | Добавьте файлы в rootfs и пересоберите payload |
| Чёрный экран / Xorg не стартует | Xorg выбрал `card0` вместо дисплейного `card1` | Проверьте `kmsdev "/dev/dri/card1"` в `/etc/X11/xorg.conf.d/20-modesetting.conf` |
| Зависание/артефакты GPU | Неподходящий `apple_perf_state` | Проверьте `apple_perf_state=3` (на J85 state 1 давал DVFS/hang); не меняйте без теста |
| `Xlib: extension "GLX" missing` / софтверный рендер | Не установлен/не подхвачен Mesa PowerVR или Zink | Проверьте `glxinfo -B` (renderer должен быть PowerVR/Zink); пересоберите Mesa/пакеты в rootfs |
| Не хватает RAM | GPU-десктоп на 1 ГБ занимает ~190 МБ | См. `docs/HARDWARE.md`, оптимизации памяти; это не ошибка драйвера |

---

## 4. Дисплей, тачскрин и автоповорот

### 4.1. Дисплей

- Драйвер: `adbe-h4` (`CONFIG_DRM_APPLE_ADBE_H4=y`, `CONFIG_DRM_SIMPLEDRM=y` как fallback).
- Панель портретная 1536×2048; рабочий стол повёрнут в ландшафт 2048×1536 (`xrandr --rotate left` в `.xinitrc`).
- Xorg: `system/etc/X11/xorg.conf.d/20-modesetting.conf` (`kmsdev /dev/dri/card1`, `glamor`, `PageFlip=true`, `TearFree=false`); `20-fbdev.conf` — запасной вариант.

Проверка:

```bash
ls -l /sys/class/drm
DISPLAY=:0 XAUTHORITY=/home/user/.Xauthority xrandr --query
dmesg | grep -iE 'adbe|drm|fb0'
```

### 4.2. Тачскрин Apple Z2 (SPI)

- Драйвер встроен: `CONFIG_TOUCHSCREEN_APPLE_Z2=y` (`drivers/input/touchscreen/apple_z2.c`, `apple-z2-s5l.c`).
- Устройство: `spi0.0`; прошивка/калибровка: `/lib/firmware/apple/j85-fwstart.z2fw` и данные калибровки в DTB.
- Если SPI-устройство не привязалось при старте, `ipad-z2-rebind.service` запускает `/usr/local/sbin/ipad-z2-rebind.sh`:
  ```sh
  echo spi0.0 > /sys/bus/spi/drivers/apple-z2/bind
  ```
- Xorg: `libinput`, калибровочная матрица в `system/etc/X11/xorg.conf.d/40-touchscreen.conf`:
  ```text
  Option "CalibrationMatrix" "0 -1 1 1 0 0 0 0 1"
  ```
  (для ландшафта после `rotate left`).

Проверка:

```bash
dmesg | grep -iE 'apple-z2|spi0.0|Touchscreen' | head -30
ls -l /sys/bus/spi/devices/spi0.0/driver
systemctl status ipad-z2-rebind --no-pager
DISPLAY=:0 XAUTHORITY=/home/user/.Xauthority xinput list
DISPLAY=:0 XAUTHORITY=/home/user/.Xauthority xinput list-props "iPad4,4 Touchscreen" | grep -i 'Calibration'
```

### 4.3. Автоповорот

- Сенсоры: `apple-oscar` (M7, `/dev/ttyS1`/serial1-0) + `iio-sensor-proxy`.
- `ipad-autorotate.service` запускает `/home/user/.local/bin/ipad-autorotate.sh` **от root** (иначе `monitor-sensor` не может claim сенсор).
- Скрипт меняет `xrandr --rotate` и `libinput Calibration Matrix` **только** у устройства с `Touchscreen` в имени; мышь/внешний указатель не трогаются.
- Ручной режим:
  ```bash
  /home/user/.local/bin/ipad-autorotate.sh --set left-up   # normal / left-up / right-up / bottom-up
  ```

Диагностика:

```bash
systemctl status iio-sensor-proxy ipad-autorotate --no-pager
journalctl -u ipad-autorotate -b --no-pager | tail -30
monitor-sensor --accel   # должно печатать Accel (запускать от root)
```

**Типовые ошибки:**

| Симптом | Причина | Решение |
|---|---|---|
| Тач не работает | `spi0.0` не привязан | `echo spi0.0 > /sys/bus/spi/drivers/apple-z2/bind`; проверьте `ipad-z2-rebind.service` |
| Координаты тача зеркальны/сдвинуты | Неверная матрица или ориентация | Проверьте матрицу в `40-touchscreen.conf` и текущий `xrandr --rotate` |
| Автоповорот не работает | Нет `iio-sensor-proxy`/сенсора или сервис запущен не от root | `systemctl restart iio-sensor-proxy ipad-autorotate`; `dmesg | grep -i oscar`; запустите `monitor-sensor` от root |
| Крутится только экран, тач — нет | Не найдено устройство `Touchscreen` | `xinput list --name-only`; проверьте имя в `ipad-autorotate.sh` |

---

## 5. Камеры (t8010 ISP)

- Модули (загружаются через `/etc/modules-load.d/ipad-camera.conf`): `t8010_isp`, а также зависимости `mc`, `videodev`, `videobuf2-common`, `videobuf2-v4l2` (подгружаются автоматически).
- Прошивки: `/lib/firmware/apple/isp-s5l8960x.bin` и набор `isp-s8000-set-*.bin`.
- Устройства: `/dev/video0` — задняя камера, `/dev/video1` — передняя.
- Просмотр: `/home/user/.local/bin/ipad-camera.sh` (`mpv`, V4L2, nv12, 1280×720@30). Повторный запуск переключает камеру; Home/двойной тап закрывает (`camera-stop.sh`).

Проверка и ручной запуск:

```bash
lsmod | grep -E 't8010_isp|videodev|videobuf2|mc'
ls -l /dev/video* /dev/media* 2>/dev/null
dmesg | grep -iE 't8010|isp|video[01]' | tail -30
# тест захвата (замените /dev/video0 на /dev/video1 для фронтальной):
DISPLAY=:0 XAUTHORITY=/home/user/.Xauthority mpv --no-config --fs --vo=x11 \
  --demuxer-lavf-format=video4linux2 \
  --demuxer-lavf-o=input_format=nv12,video_size=1280x720,framerate=30 \
  av://v4l2:/dev/video0
```

**Типовые ошибки:**

| Симптом | Причина | Решение |
|---|---|---|
| `/dev/video0` нет | Не загружен `t8010_isp` или нет прошивки | `cat /etc/modules-load.d/ipad-camera.conf`; `modprobe t8010_isp`; проверьте `dmesg` и файлы `isp-*` в `/lib/firmware/apple/` |
| `No such device` при открытии | Камера уже занята другим процессом или ISP не поднялся | `pkill mpv`; перезагрузите модуль: `rmmod t8010_isp && modprobe t8010_isp` |
| Чёрный экран | Неверный формат/устройство | Проверьте `v4l2-ctl -d /dev/video0 --list-formats-ext`; образ использует `nv12 1280x720@30` |
| Нет доступа к `/dev/video*` | Пользователь не в группе `video` | `usermod -aG video user` и перелогиниться (в образе уже должно быть) |

---

## 6. Звук (CS42L81 + CS35L19 + S8000 MCA)

- Драйверы-модули: `snd_soc_cs42l81`, `snd_soc_cs35l19`, `snd_soc_apple_s8000_mca`, `snd_soc_simple_card`, `snd_soc_audio_graph_card2`, `snd_soc_core`, `snd_pcm_dmaengine`.
- DTB: кодек CS42L81, маршрут `Headphones -> HPOUT`, jack-детект `spi1.0-jack` (IRQ CS42L81, GPIO 13). **Без правильного DTB звук и jack-детект не заработают даже с модулями.**
- Карта: `iPad mini Headset`; проверяется `aplay -l`.
- Громкость: `volume-key.sh` через `wpctl` (PipeWire/WirePlumber); `XDG_RUNTIME_DIR=/run/user/1000`.
- Автопереключение на наушники не настроено: по умолчанию sink — `platform-sound-speakers`.

Проверка:

```bash
lsmod | grep -E 'snd_soc|cs42|cs35|s8000|snd_pcm'
aplay -l
cat /proc/asound/cards
dmesg | grep -iE 'cs42|cs35|snd|jack|sound' | tail -40
# от пользователя:
XDG_RUNTIME_DIR=/run/user/1000 wpctl status
speaker-test -c 2 -t wav -l 1
```

**Типовые ошибки:**

| Симптом | Причина | Решение |
|---|---|---|
| `aplay -l`: no soundcards | Не загружены модули или DTB без кодека | `modprobe snd_soc_audio_graph_card2`; проверьте `dmesg`; смену DTB делайте только холодной загрузкой через DFU |
| Звук есть, но тихий/нет в наушниках | Не выбран маршрут/sink | `wpctl status`, `wpctl set-default <id>`; автопереключение не настроено |
| Кнопки громкости не работают | Нет Openbox-биндинга или `wpctl` без runtime-dir | Проверьте `~/.config/openbox/rc.xml`, `volume-key.sh`, `XDG_RUNTIME_DIR` |
| Jack-детект не появляется | DTB без IRQ CS42L81 | Нужен DTB из `kernel/s5l8960x-j85.dtb` (с патчем jack) и холодная загрузка |

---

## 7. Bluetooth (BCM4324B5 / UART)

- Драйверы: `hci_uart`, `btbcm`, `bluetooth` (модули).
- Прошивка: `/lib/firmware/brcm/BCM.apple,j85.hcd` (и `-MUR.hcd`).
- Ожидаемые строки `dmesg`: `Bluetooth: hci0: BCM4324B5`, `BCM4324B5 'brcm/BCM.apple,j85.hcd' Patch`.

Проверка:

```bash
lsmod | grep -E 'bluetooth|hci_uart|btbcm'
hciconfig -a 2>/dev/null || bluetoothctl list
dmesg | grep -iE 'bluetooth|hci0|btbcm' | tail -30
rfkill list bluetooth
```

Если `hci0` нет: проверьте `hci_uart`/`btbcm` и файл `.hcd`; `modprobe hci_uart` и `dmesg`. Bluetooth-профили (A2DP и т.п.) зависят от установленных пакетов BlueZ/PipeWire и настраиваются отдельно.

---

## 8. Сенсоры, батарея, подсветка, кнопки

- **M7/сенсоры:** драйвер `apple-oscar` (встроен, `CONFIG_APPLE_OSCAR=y`), прошивка `/lib/firmware/apple/s5l8960x-oscar.bin`, `smartio`. Виден в `dmesg` как `apple-oscar serial1-0: M7 firmware ... patched to send the accelerometer only when it moves`. Поверх — `iio-sensor-proxy`; ALS ct819 — через IIO.
  ```bash
  dmesg | grep -iE 'oscar|iio|als|light' | tail -20
  ls /sys/bus/iio/devices/
  systemctl status iio-sensor-proxy --no-pager
  ```
- **Батарея/зарядка:** `bq27xxx` по HDQ + `tristar` charger (`/sys/class/power_supply/battery`, `capacity`, `status`); скрипт `battery-status.sh` для панели LXQt.
  ```bash
  ls /sys/class/power_supply/
  cat /sys/class/power_supply/battery/capacity /sys/class/power_supply/battery/status
  ```
- **Подсветка:** `backlight_apple_pmic`/`backlight_apple_dwi` (built-in), `/sys/class/backlight/`.
- **Кнопки:** громкость (`XF86AudioRaiseVolume/LowerVolume/Mute` → `volume-key.sh`), Home (`XF86HomePage` → `camera-stop.sh` + `ToggleShowDesktop`) в `system/home/user/.config/openbox/rc.xml`.
- **RTC/PMIC:** `rtc0` (`rtc-apple-pmic`), `hwclock -r`.

---

## 9. USB-сеть и USB gadget

В установленной системе:

- `usb0` настраивается `/usr/local/sbin/ipad-usb0-net.sh` (`ipad-usb0-net.service`): `172.16.42.1/24`, удаляется default-маршрут через `172.16.42.2`.
- NetworkManager игнорирует `usb0` (`/etc/NetworkManager/conf.d/unmanaged-usb0.conf`); в overlay есть совместимый `usb0.nmconnection`, но он не должен конфликтовать с сервисом.
- Сам gadget (configfs NCM/RNDIS) создаётся initramfs при загрузке (`init_functions.sh`, `setup_usb_network`); поэтому после **холодной загрузки через `boot_arch.sh`** USB-сеть появляется автоматически. `ipad-usb-keepalive.service` не даёт USB-устройствам заснуть.
- На хосте интерфейс: `05ac:4142` (NCM) или `0525:a4a2` (RNDIS), адрес хоста `172.16.42.2/24`.

Проверка:

```bash
ip -br addr show usb0
systemctl status ipad-usb0-net ipad-usb-keepalive NetworkManager --no-pager
cat /sys/class/net/usb0/address
# на хосте:
lsusb | grep -E '05ac:4142|0525:a4a2'
ip -br addr | grep 172.16.42
```

Если `usb0` пропал после перезагрузки — вероятно, система была перезагружена без пересоздания gadget configfs (kexec/warm reboot). Холодная загрузка через DFU + `scripts/boot_arch.sh` пересоздаёт gadget.

---

## 10. kexec / перезагрузка

- kexec-перезагрузка работает как warm reboot, но **не переинициализирует дисплей** (`adbe-h4` ошибка `0x1802`, красный экран `simpledrm`) и **не применяет новый DTB**.
- Обычный `reboot` может пройти иначе, чем холодный старт; при проблемах с дисплеем/DTB/драйверами используйте холодную загрузку: DFU → `scripts/boot_arch.sh`.
- Для смены DTB/ядра/драйверов, встроенных в ядро (`=y`), kexec не подходит.

---

## 11. Проверка «всё ли на месте» одним блоком

```bash
echo '== kernel'; uname -a
echo '== failed units'; systemctl --failed --no-pager
echo '== modules'; lsmod | grep -E 'apple_a7_wlan|brcmfmac|powervr|t8010|cs42|cs35|oscar|hci_uart|btbcm' | sort
echo '== params'; for m in apple_a7_wlan brcmfmac powervr; do echo "-- $m"; for p in /sys/module/$m/parameters/*; do [ -f "$p" ] && echo "$(basename "$p")=$(cat "$p" 2>/dev/null)"; done; done
echo '== firmware'; ls /lib/firmware/apple/gfx-s5l8960x*.bin /lib/firmware/apple/j85-fwstart.z2fw /lib/firmware/apple/isp-s5l8960x.bin /lib/firmware/apple/s5l8960x-oscar.bin /lib/firmware/brcm/brcmfmac43241-j85-usb.bin /lib/firmware/brcm/BCM.apple,j85.hcd 2>&1
echo '== devices'; ls -l /dev/dri /dev/video* /dev/zram0 2>&1; ls /sys/class/net
echo '== dmesg'; dmesg | grep -iE 'apple_a7_wlan|brcmfmac|powervr|adbe|apple-z2|t8010|cs42|oscar|hci0|error|fail' | tail -60
```

---

## 12. Как пересобирать драйверы (для разработчиков)

В репозитории **нет исходников ядра** — только готовые `kernel/Image.gz`, `kernel/s5l8960x-j85.dtb` и модули внутри `payload/rootfs.tar.gz`. Чтобы изменить драйвер:

1. Возьмите исходное дерево, на котором собрано ядро (OrchardLinux/HoolockLinux + патчи проекта; config — `work/orchard-j85-trim.config` / актуальный `orchard-full.config` в рабочем дереве мейнтейнера).
2. Включите нужные опции (`=m` для модулей или `=y` для встроенных):
   - Wi-Fi: `CONFIG_APPLE_A7_WLAN=m`, `CONFIG_BRCMFMAC=m`, `CONFIG_BRCMFMAC_USB=y`;
   - GPU: `CONFIG_DRM_POWERVR=m`, `CONFIG_DRM_POWERVR_APPLE=y`;
   - камеры: `CONFIG_MEDIA_SUPPORT=m`, `CONFIG_VIDEO_T8010_ISP=m` (и зависимости V4L2);
   - звук: `CONFIG_SND_SOC_CS42L81=m`, `CONFIG_SND_SOC_CS35L19=m`, `CONFIG_SND_SOC_APPLE_S8000_MCA=m`;
   - тачскрин: `CONFIG_TOUCHSCREEN_APPLE_Z2=y`; дисплей: `CONFIG_DRM_APPLE_ADBE_H4=y`.
3. Соберите ядро/модули и DTB (при изменении DTS).
4. Для модулей: скопируйте `.ko` в `/lib/modules/$(uname -r)/kernel/...`, выполните `depmod -a`; для встроенных драйверов/DTB — замените `Image.gz`/`s5l8960x-j85.dtb` в `kernel/` и загрузитесь холодно через DFU (`scripts/boot_arch.sh`).
5. Обновите `payload/rootfs.tar.gz` (прошивки/модули/конфиги) и пересоберите `installer-initramfs.cpio.gz` (`scripts/make-installer-initramfs.sh`), затем `scripts/package-release.sh`. **Не кладите в git бинарники прошивок и большие payload-файлы** — только GitHub Releases.

Полезные пути в исходниках (могут отличаться в зависимости от дерева):

```text
drivers/usb/host/apple-a7-wlan.c                  # apple_a7_wlan
drivers/net/wireless/broadcom/brcm80211/brcmfmac/ # brcmfmac
drivers/gpu/drm/... (PowerVR)                     # powervr (DRM_POWERVR_APPLE)
drivers/media/platform/apple/isp/                 # t8010_isp
drivers/input/touchscreen/apple_z2.c              # touchscreen
drivers/gpu/drm/adbe/                             # adbe-h4 display
arch/arm64/boot/dts/apple/s5l8960x-*.dtsi         # DTB (j85ap/mini2)
```

---

## 13. Что приложить к issue о драйвере

1. Модель/версия: `iPad4,4` / `j85ap`, `uname -a`, `git rev-parse HEAD` установщика.
2. Вывод блока из раздела 11 (уберите серийники/ECID/личные данные).
3. `dmesg` целиком (или последние 200 строк) и `journalctl -b -u apple-a7-wifi -u ipad-autorotate --no-pager` при необходимости.
4. Что уже пробовали (перезагрузка cold/DFU, `modprobe`, пересборка).
5. Если проблема воспроизводится после чистой установки — укажите, какой payload/релиз использовался и проверяли ли `sha256sum -c payload/SHA256SUMS`.
