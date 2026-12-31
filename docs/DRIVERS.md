# Драйверы iPad mini 2 Wi-Fi (iPad4,4 / j85ap): точные инструкции

Этот документ описывает, **какие драйверы и прошивки отвечают за железо**, в каком порядке они должны загружаться, как проверить каждый узел и что делать, если он не работает. Почти все проблемы на устройстве связаны не с установщиком, а с порядком инициализации драйверов, параметрами модулей, прошивками в `/lib/firmware` или DTB.

> Все команды ниже выполняются **на iPad по SSH** (`root@172.16.42.1`, пароль по умолчанию `1234`) или через консоль. Для изменения модулей/DTB нужны исходники ядра (в репозитории их нет, см. раздел 12).
>
> **Как устроена работа каждого драйвера внутри** (инициализация, регистры/параметры, цепочка данных, power management, debugfs) — см. раздел [14. Полная роспись работы драйверов](#14-полная-роспись-работы-драйверов).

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
- Xorg: `system/etc/X11/xorg.conf.d/20-modesetting.conf` (`kmsdev /dev/dri/card1`, `glamor`, `TearFree=true`, `PageFlip=false`); `20-fbdev.conf` — запасной вариант. `TearFree` включает shadow-буфер и синхронизацию с vblank, устраняя tearing; `PageFlip` с `TearFree` несовместим. Этот файл дублируется в `overlay.tar.gz`, поэтому установщик кладёт его поверх rootfs без пересборки rootfs.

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

---

## 14. Полная роспись работы драйверов

Ниже — не только команды, но и **что именно делает драйвер**: откуда он берёт параметры, какую последовательность операций выполняет, как отдаёт устройство в userspace и что ломается при отклонении от этой последовательности. Описание основано на исходниках ядра, из которых собран `kernel/Image.gz`, и на реальном выводе устройства (`7.4.0+`, iPad4,4 / j85ap).

### 14.1. Карта: драйвер → устройство → прошивка → userspace

| Подсистема | Драйвер (модуль/встроен) | Устройство / узел | Прошивка | Userspace |
|---|---|---|---|---|
| Wi-Fi транспорт | `apple_a7_wlan` (`=m`) | HSIC PHY + EHCI1 port 1 + PMU GPIO | — | `a7-wifi-up.sh`, `apple-a7-wifi.service` |
| Wi-Fi | `brcmfmac` (`=m`) + `brcmfmac_wcc`, `brcmutil`, `cfg80211` | USB `0a5c:bd1c` → `wlan0` | `/lib/firmware/brcm/brcmfmac43241-j85-usb.bin` | NetworkManager, `nm-applet` |
| GPU | `powervr` (`=m`) + `drm_gpuvm`/`gpu_sched`/`drm_exec` | `201000000.gpu` → `card0`, `renderD128` | `apple/gfx-s5l8960x.bin`, `apple/gfx-s5l8960x-border.bin` | Mesa (Vulkan/Zink/GLES/GL), Xorg glamor |
| Дисплей | `adbe-h4` (`=y`) + `simpledrm` (`=y`) | `206200000.display-pipe` → `card1`, `card1-eDP-1`, `fb0` | — (панель/калибровка в DTB) | Xorg `modesetting` (`kmsdev card1`), `xrandr` |
| Тачскрин | `apple-z2` (`=y`), SPI `spi0.0` | input `iPad4,4 Touchscreen` | `apple/j85-fwstart.z2fw` + персоналия из ADT/m1n1 | libinput, Xorg `40-touchscreen.conf`, `ipad-autorotate.sh` |
| Камеры | `t8010_isp` (`=m`) + `videobuf2-*`, `videodev`, `mc` | `205b00000.isp` → `/dev/video0`, `/dev/video1` | `apple/isp-s5l8960x.bin`, `apple/isp-s8000-set-*.bin` | `ipad-camera.sh` + `mpv` (V4L2) |
| Звук | `snd_soc_cs42l81`, `snd_soc_cs35l19`, `snd_soc_apple_s8000_mca`, `snd_soc_simple_card`, `snd_soc_audio_graph_card2` (`=m`) | ASoC card `iPad mini Headset`, `spi1.0-jack` | — (регистры кодека задаются драйвером; DTB) | ALSA, PipeWire/WirePlumber, `wpctl`, `volume-key.sh` |
| Bluetooth | `hci_uart` + `btbcm` + `bluetooth` (`=m`) | `hci0` (BCM4324B5) | `/lib/firmware/brcm/BCM.apple,j85.hcd`, `BCM.apple,j85-MUR.hcd` | BlueZ (`bluetoothctl`) |
| Сенсоры/M7 | `apple-oscar` (`=y`, IIO) | `serial1-0` (M7), IIO accel/gyro/mag | `apple/s5l8960x-oscar.bin`, `apple/s5l8960x-smartio.bin` | `iio-sensor-proxy` → D-Bus `net.hadess.SensorProxy` → `monitor-sensor` → автоповорот |
| Батарея/зарядка | `bq27xxx` (HDQ), `tristar` charger, `apple-pmic` | `/sys/class/power_supply/battery`, `lightning` | — | `battery-status.sh`, панель LXQt |
| Подсветка/RTC/GPIO | `backlight_apple_dwi`, `backlight_apple_pmic`, `rtc-apple-pmic`, `gpio-apple-d2365` (`=y`) | `/sys/class/backlight`, `rtc0`, gpiolib | — | sysfs, systemd |
| USB gadget | DWC2 UDC (`20c100000.usbdev`) + configfs gadget | `usb0` (NCM/RNDIS), UDC | — | initramfs создаёт gadget; `ipad-usb0-net.sh` настраивает IP; хост получает `172.16.42.2` |

Общая логика: **DTB описывает проводку и ресурсы** (адреса, IRQ, GPIO, power domains, прошивки), **драйвер ядра** выполняет инициализацию и отдаёт стандартный интерфейс (netdev, DRM, input, V4L2, ALSA, IIO, tty), **userspace** (systemd-юниты, скрипты, Xorg, NetworkManager, PipeWire) настраивает и использует его. Поэтому ошибка в DTB или порядке юнитов не лечится переустановкой пакетов.

### 14.2. Wi-Fi: `apple_a7_wlan` + `brcmfmac` (полная цепочка)

**Что делает `apple_a7_wlan`.** Это не Wi-Fi драйвер, а «владелец транспорта» HSIC/EHCI для радиомодуля BCM43241. Его исходник — `drivers/usb/host/apple-a7-wlan.c` (+ `apple-a7-wlan-hcd.h`). Он вызывается как `module_init(observer_init)` и работает так:

1. **Читает описание платы из DTB** (узел `apple,s5l8960x-hsic-wlan`): адреса HSIC PHY и EHCI, IRQ EHCI, номер корневого порта (у iPad mini 2 — EHCI1 port 1; у iPad Air — EHCI0 port 3), PMGR power domains (HSIC PHY и USB2HOST), GPIO `HOST_READY`/`DEVICE_READY`, PMIC с линией сброса радио (`pmic@3c`, PMU GPIO3), PID (`usb_pid=0xbd1c`) и `rom-chip=0x4324`.
2. **Захватывает PMIC и GPIO**: находит `apple,i2c-pmic`, читает состояние PMU GPIO (эталон J72: `0x09`), берёт `HOST_READY` как exclusive gpiod-потребитель, сохраняя направление/mux.
3. **Поднимает PHY и питание**: через regmap/PMGR читает состояния доменов, проверяет, что они ready; для HSIC PHY трогает `control`/`config` (эталон `0x04`/`0x153`), записывает PMU GPIO `0x09 → 0x0b` (снятие сброса радио) и проверяет, что значение совпало с эталоном (иначе зависимая запись отклоняется — логика `gate()`).
4. **Инициализирует EHCI**: проверяет `CAPLENGTH/HCSPARAMS/HCCPARAMS` (`0x01000010`, `0x1313`, `0x2a026`), сбрасывает/запускает контроллер, настраивает порт, снимает `HOST_READY` и ждёт окно готовности (`DEVICE_READY`, 50 сэмплов по ~2 мс), проверяет, что `HOST_READY` и EHCI-регистры соответствуют эталону.
5. **Строгий ROM-gate**: перечисляет устройство на корневом порту (USB VID `0a5c`, PID `0xbd1c`), читает ROM-идентификаторы (`chip 0x4324`, rev 6, RAM `0x90000`, remap `0x60000000`) и сверяет с DTB/эталоном.
6. **Публикует сессию**: только при `confirm_native=1`, `keep_active=1`, успешном ROM-gate и `result==0` оставляет EHCI-контроллер активным (`HCD retained ACTIVE`) и выставляет `session_active=Y`. После этого `brcmfmac` может забрать устройство. Если что-то не сошлось — выполняет `cleanup_session()`: возвращает `HOST_READY` в 0, останавливает EHCI, возвращает PMU GPIO `0x0b → 0x09` и PHY в исходное состояние, пишет причину в `status`.

Параметры модуля (`/sys/module/apple_a7_wlan/parameters/`):

- `confirm_native` (0400, bool) — требовать нативный ROM-идентификатор (без него модуль не публикует сессию); в образе передаётся `confirm_native=1`.
- `keep_active` (0400, bool) — не останавливать HCD после проверки, оставить контроллер для `brcmfmac`; в образе `keep_active=1`.
- `session_active` (0440, bool, read-only) — `Y`, когда сессия опубликована и HCD активен.
- `status` (0440, read-only) — подробный снимок всех этапов: `board=`, `result=`, `observed/restored`, `phy_*`, `pmu_*`, `host_*`, `ehci_*`, `rom_*`, `enumerate_result`, `radio_vid/pid`, `suspend_result`, `detach_result`.
- `stop` (0200, write-only) — root может записать `1`, чтобы корректно завершить сессию (снять `session_active`, выполнить cleanup); используется для перезапуска Wi-Fi без перезагрузки.

**Что делает `brcmfmac`.** После `session_active=Y` в системе есть USB-устройство `0a5c:bd1c` (boot ROM). Модуль `brcmfmac` (с `options brcmfmac hsic_bind=1`) матчится на него, скачивает прошивку `brcm/brcmfmac43241-j85-usb.bin` (через `request_firmware`), выполняет `brcmf_usb_probe_phase2` (перезапуск HSIC-шины), загружает CLM/TXCAP (если файлов нет — пишет `no clm_blob`/`no txcap_blob`, но продолжает), инициализирует firmware `BCM4324/1`, регистрирует `wlan0` в `cfg80211`. Дальше `wlan0` — обычный netdev, которым управляет NetworkManager.

**Почему порядок критичен.** Если `apple_a7_wlan` не загружен или `session_active != Y`, `brcmfmac` не увидит USB-устройство (или увидит, но не сможет его привязать). Если USB-устройства заснут из-за autosuspend, `radio did not enumerate`/`brcm_usb_probe` не сработают — поэтому `ipad-usb-keepalive.service` выполняется **до** `apple-a7-wifi.service`. Если `apple_a7_wlan` выгрузить/перезагрузить без `stop`/cleanup, EHCI и PMU GPIO остаются в промежуточном состоянии — отсюда рекомендация: сначала `rmmod brcmfmac ...`, затем `rmmod apple_a7_wlan`, потом заново `a7-wifi-up.sh`.

**Диаграмма состояний:**

```text
insmod apple_a7_wlan confirm_native=1 keep_active=1
  ├─ DTB → board/ports/GPIO/PMU/PHY/EHCI
  ├─ PMU GPIO 0x09 → 0x0b (release radio reset)
  ├─ PHY control/config → EHCI init → HOST_READY/DEVICE_READY window
  ├─ EHCI root port enumerate → ROM gate (0a5c:bd1c, 0x4324)
  └─ keep_active && confirm_native && ROM ok
        ├─ YES: session_active=Y, HCD retained
        │        └─ brcmfmac probe → firmware brcmfmac43241-j85-usb.bin
        │              → HSIC reset → wlan0 → NetworkManager
        └─ NO : cleanup → HOST_READY=0, EHCI stop, PMU 0x0b→0x09, PHY restore
                 (причина в status, result != 0)
```

### 14.3. GPU: `powervr` (PowerVR Rogue A7 / G6430, AGXG3)

**Драйвер.** `powervr` собран из `drivers/gpu/drm/imagination/` (PowerVR DRM) с Apple-обвязкой `pvr_apple.c`, `pvr_apple_s8003.c` (A7/A8), `pvr_apple_layout.c`. A7 определяется как вариант `s8003_variant_a7` / `t7000_soc_a7`, BVNC `1.70.4.3` (4 кластера). Модуль загружается через `/etc/modules-load.d/powervr.conf`; параметры — `/etc/modprobe.d/powervr.conf`.

**Что описано в DTB** (`gpu@201000000`): `reg` = `rgx` (0x201000000), `fender` (0x201e00000), `pmgr` (0x20e000000), `bridges` (0x201f00000); `power-domains = <&ps_gfx>`; 5 IRQ; `operating-points-v2 = <&gpu_opp>`; `firmware-name = "apple/gfx-s5l8960x.bin"`.

**Что делает драйвер при probe/работе:**

1. Читает DT, включает domain `ps_gfx` (через PMGR/DWI), загружает основной firmware `gfx-s5l8960x.bin` и border-firmware `gfx-s5l8960x-border.bin` (`request_firmware`).
2. По OPP-таблице (`s5l8960x_mhz = {0, 330, 390, 450, 165, 195, 225}`, `s5l8960x_mv = {600, 871, 937, 1000, 871, 937, 1000}`) и полю `apple_perf_state` выбирает состояние производительности Fender. Для A7 по умолчанию используется фиксированное состояние (`fixed_perf_state`), если не включён `apple_devfreq=1`. В образе выбрано `apple_perf_state=3` (на J85 state 1 давал проблемы DVFS/hang; state 3 стабилен). `apple_perf_state=0` означает «использовать дефолт чипа».
3. Загружает Apple GFX firmware на IOP-сопроцессор GPU (у A7 свой MMU; драйвер создаёт scratch-страницу по GPU VA `0xff_ffff_f000`), поднимает Fender/PLL, читает `CORE_REVISION`/`CORE_ID`, регистрирует DRM-устройство `card0` и render-узел `renderD128`.
4. **Runtime PM:** каждый job держит reference на устройство; после простоя (по умолчанию ~1 с) firmware останавливается и домен `ps_gfx` выключается; при новом job firmware загружается заново. Поэтому в `dmesg` возможны повторяющиеся сообщения о `doorbell rung with PLL5 relocking` — это штатное поведение Fender.
5. **Отправка работы:** jobs (geometry/fragment) кладутся в work rings firmware, завершение определяется по stamps/events firmware (опрос `apple_poll_us=100` мкс и быстрые проверки после события). `a7_util_target=40` задаёт цель утилизации для губернатора firmware (читается при старте firmware; Apple использует 95, здесь 40 — компромисс по нагреву/энергии).
6. **DRM/userspace:** `card0`/`renderD128` — GPU; Mesa (Vulkan PowerVR + Zink) и Xorg glamor используют render-узел. Дисплейный `card1` (adbe-h4) — отдельный DRM-устройство; Xorg намеренно настроен на `card1`.

**Параметры модуля** (`/sys/module/powervr/parameters/`): `exp_hw_support=1` (разрешает A7, иначе драйвер считает GPU неподдерживаемым), `apple_perf_state=3`, `a7_util_target=40`, `apple_devfreq=0`, `apple_fw_deps=1` (для A9), `apple_poll_us=100`. Сообщение `Running on unsupported hardware; you may encounter bugs!` — следствие `exp_hw_support=1`, не ошибка.

**Почему warning про неподдерживаемое железо и почему `card1`:** A7 в mainline PowerVR DRM числится неподдерживаемым, но Apple-обвязка `pvr_apple_s8003.c` содержит отдельный вариант для `s5l8960x`; `exp_hw_support=1` снимает проверку. Дисплей же обслуживает отдельный драйвер `adbe-h4`, поэтому у него свой minor (`card1`), а не `card0`.

### 14.4. Дисплей: `adbe-h4`

- Встроенный DRM-драйвер `drivers/gpu/drm/adbe/adbe_h4.c` (+ `adbe_drv.c`, `adbe_scaler.h`) обслуживает display-pipe `206200000.display-pipe`; в `dmesg`: `[drm] Initialized adbe-h4 1.0.0 ...` и `fb0: adbe-h4drmfb frame buffer device`.
- Даёт `/dev/dri/card1` и connector `card1-eDP-1` (в sysfs). `simpledrm` остаётся fallback, если adbe-h4 не поднялся (например, после kexec — тогда возможен красный экран simpledrm).
- Панель портретная 1536×2048 (32 bpp, stride `0x1800`); поворот в ландшафт делает userspace (`xrandr --rotate left` в `.xinitrc` и `ipad-autorotate.sh`).
- Xorg `modesetting` на `card1` с `glamor`, `TearFree=true`, `PageFlip=false`; `20-fbdev.conf` — запасной fbdev-конфиг. `TearFree` устраняет разрывы изображения (tearing): Xorg рисует в shadow-буфер и отдаёт кадр по vblank; `PageFlip` при этом не используется.
- Драйвер не хранит прошивку в `/lib/firmware`; инициализация панели/калибровки — через DTB и bootloader.

### 14.5. Тачскрин: `apple-z2`

- Встроенный SPI-драйвер `drivers/input/touchscreen/apple_z2.c` (+ `apple-z2-s5l.c`, заголовки `apple_z2_j72.h`, `apple_z2_d21.h`, `apple_z2_n61.h`). В DTB — узел `spi0.0` с `apple,z2`-совместимым контроллером, прерыванием и калибровкой.
- **Выбор прошивки:** драйвер смотрит `apple,firmware-prefix` и `apple,hid-merge-personality` (персоналию контроллера, которую m1n1 передаёт из ADT). Имя файла — `<prefix>-<personality>.bin` (нижний регистр, запятая → дефис); если персоналия не передана, берётся `firmware-name` (в образе `apple/j85-fwstart.z2fw`). Чужая персоналия не подставляется: при отсутствии нужного файла тач остаётся выключенным, а в лог пишется имя.
- **Протокол:** SPI-команды чтения прерывания `0xEB` / ответ `0xE1`, кадры `0x90`; до 10 пальцев (multi-touch), сила `0..2047`. Драйвер поднимает питание/часы, загружает firmware, включает IRQ, создаёт input-устройство `iPad4,4 Touchscreen` (ABS_MT_*).
- **Калибровка:** коэффициенты из DTB применяются драйвером; поверх Xorg/libinput может применяться `CalibrationMatrix` (см. `40-touchscreen.conf`) для соответствия повёрнутому экрану. Если SPI-устройство не успело привязаться при холодном старте, `ipad-z2-rebind.service` пишет `spi0.0` в `/sys/bus/spi/drivers/apple-z2/bind`.
- **Автоповорот** — не часть драйвера: `apple-oscar` + `iio-sensor-proxy` дают ориентацию, `ipad-autorotate.sh` (root) меняет `xrandr` и `libinput Calibration Matrix` только у тачскрина.

### 14.6. Камеры: `t8010_isp` (H9 ISP, режим A7 / S5L8960X v3)

- Исходник `drivers/media/platform/apple/isp/t8010_isp.c` — bring-up драйвер семейства Apple ISP. Для A7 (S5L8960X, версия 3) используется та же схема, что у A8: **ISP — отдельный ARM64-процессор**, который исполняет прошивку Apple из DRAM.
- **Прошивки:** `apple/isp-s5l8960x.bin` (основная) и `apple/isp-s8000-set-*.bin` (наборы параметров/калибровок для сенсоров). Драйвер грузит их через `request_firmware` при старте потока.
- **Окно памяти:** драйвер создаёт окно через DART ISP (256 МБ адресуемого пространства, firmware в начале, по умолчанию окно 192 МБ); внутри окна размещаются IPC-память, heap прошивки, shared-аллокации и буферы кадров. Адреса, которые видит ISP, относительны базы firmware.
- **Загрузка прошивки:** handshake через 8 scratch-регистров, затем обмен по кольцам слотов по 64 байта (`TERMINAL`, `IO`, `DEBUG`, `BUF_H2T`, `BUF_T2H`, `SHAREDMALLOC`, `IO_T2H`) через doorbell-регистр и одно прерывание. У A7 две пары PMU-гейтов; своих camera rails/flash в ADT нет.
- **Питание:** PMU-гейты, PMGR-домены ISP, refclk сенсоров; firmware сама управляет сенсорами по своим I2C-шинам и shutdown-линиям. Прошивка стартует при первом выделении буферов (первом `REQBUFS`/очереди) и выключается, когда исчезает последний буфер. Одновременно может работать только одна камера.
- **V4L2:** два capture-устройства: `/dev/video0` — задняя (канал 0), `/dev/video1` — передняя (канал 1); формат NV12, размер масштабируется ISP от сенсорного режима с тем же aspect ratio. `ipad-camera.sh` открывает `av://v4l2:/dev/video0|1` через `mpv` (nv12, 1280×720@30). В образе нет вспышки/фонаря (A7 без flash).
- **Debugfs:** `s5l8960x-isp/` с файлами `power`, `boot`, `cmd` (сырые команды в IO-кольцо), `queue`, `frame`, `setfile`, `regs`, `pins` — для отладки bring-up (обычно нужен root и смонтированный debugfs).
- **Почему камеры «капризные»:** это не UVC-камера, а полноценный сопроцессор с firmware; если не загружен `t8010_isp`, нет `isp-*.bin` или занят буфер, V4L2-узел не появится/вернёт ошибку. Перезагрузка модуля (`rmmod t8010_isp && modprobe t8010_isp`) допустима, только когда никто не держит `/dev/video*`.

### 14.7. Звук: ASoC-граф CS42L81 + CS35L19 + S8000 MCA

- **Компоненты:** `snd_soc_apple_s8000_mca` (цифровой аудио-контроллер/шина MCA), `snd_soc_cs42l81` (кодек, SPI), `snd_soc_cs35l19` (усилители динамиков, I2C), `snd_soc_simple_card` / `snd_soc_audio_graph_card2` (ASoC-графы, связывающие DAI'ы по DTB), `snd_pcm_dmaengine` (DMA).
- **CS42L81:** Apple-специфичный кодек Cirrus Logic без публичного даташита; драйвер `sound/soc/codecs/cs42l81.c` реконструирован из iOS-драйвера. Управление по SPI: запись `6C page reg 00 val`, чтение `6D page reg 00 xx` (5 байт). Драйвер настраивает питание, клоки (кодек — провайдер BCLK/LRCK от MCLK, `CLK_CTL=0x80`), маршруты DAC/ADC, усилители для `Headphones -> HPOUT`; экспортирует DAPM-маршруты и controls (громкость и т.д.).
- **CS35L19:** усилители динамиков, управление по I2C; участвуют в маршруте speakers.
- **Jack-детект:** IRQ от CS42L81 на GPIO13; в DTB узел `spi1.0-jack` регистрирует input-устройство; драйвер кодека отдаёт событие jack insert/remove в ASoC/ALSA. **Без DTB-патча с IRQ GPIO13 jack-детект не работает.**
- **ASoC-карта** называется `iPad mini Headset` (видна в `aplay -l` / `/proc/asound/cards`). Userspace: PipeWire/WirePlumber управляет sink/source; по умолчанию sink — `platform-sound-speakers`. Автоматического переключения на наушники нет: при необходимости выбрать sink вручную (`wpctl status`, `wpctl set-default`).
- **Почему нельзя чинить звук только `modprobe`:** маршруты и jack зависят от DTB и от наличия всех модулей; изменение DTB требует холодной загрузки через DFU.

### 14.8. Bluetooth: `hci_uart` + `btbcm`

- Ядро использует `hci_uart` (протокол H4) и `btbcm` (Broadcom-прошивка/инициализация); UART-порт/пин-контроль описаны в DTB.
- При probe `hci0` (`dmesg`: `BCM4324B5`, затем `BCM.apple,j85.hcd Patch`) драйвер загружает `/lib/firmware/brcm/BCM.apple,j85.hcd`, применяет patch и создаёт HCI-устройство; адрес по умолчанию `43:24:b3:00:1f:ac` (генерируется, если в железной части не задан).
- Userspace: BlueZ (`bluetoothd`, `bluetoothctl`), профили (A2DP/HID) — через BlueZ/PipeWire; в образе нет сопряжённых устройств.
- Диагностика: `hciconfig`/`bluetoothctl list`, `rfkill list bluetooth`, `dmesg | grep -i hci0`; если hcd-файла нет — `Direct firmware load ... failed`, hci0 не поднимется.

### 14.9. Сенсоры и M7: `apple-oscar`

- Драйвер `drivers/iio/imu/apple-oscar.c` управляет сопроцессором M7 (портал `serial1-0` / UART2, `apple,s5l8960x-oscar`), который сам опрашивает акселерометр/гироскоп/магнитометр.
- Загружает прошивку `apple/s5l8960x-oscar.bin` (и `smartio`), патчит её, чтобы акселерометр слал данные только при движении (экономия энергии — в `dmesg`: `patched to send the accelerometer only when it moves`), и публикует IIO-устройства (accel/gyro/magn).
- `iio-sensor-proxy` читает IIO и выставляет D-Bus `net.hadess.SensorProxy` (`AccelerometerOrientation`, `LightLevel`, `CompassHeading` и т.д.). `monitor-sensor` (от root, так как нужен claim сенсора) слушает изменения; `ipad-autorotate.sh` преобразует ориентацию в `xrandr --rotate` + калибровочную матрицу тачскрина.
- ALS ct819 — отдельный IIO-драйвер (подсветка/датчик света); влияет на `iio-sensor-proxy` LightLevel.
- Если `apple-oscar` не загрузился/нет firmware — `iio-sensor-proxy` не даст ориентацию, автоповорот «застынет»; ручной `--set` продолжит работать.

### 14.10. Батарея, зарядка, подсветка, RTC, GPIO

- **bq27xxx (HDQ, 1-Wire):** драйвер газового счётчика батареи `BATTERY_BQ27XXX_HDQ` через UART/HDQ; создаёт `/sys/class/power_supply/battery` с `capacity`, `status` (`Charging`/`Discharging`/`Full`), `voltage_now`, `current_now`, `temp` и др. `battery-status.sh` читает только `capacity`/`status`.
- **Tristar charger** (`APPLE_TRISTAR_CHARGER`): определяет USB-роль/зарядку, связан с `usbdev` через endpoint'ы в DTB; создаёт `power_supply` `lightning` и участвует в USB role switch.
- **Backlight:** `backlight_apple_dwi`/`backlight_apple_pmic` управляют яркостью панели (`/sys/class/backlight/*/brightness`).
- **RTC:** `rtc-apple-pmic` (`rtc0`), системное время синхронизируется systemd-timesyncd/NTP при наличии сети.
- **GPIO:** `gpio-apple-d2365` (gpiolib), pinctrl `20e300000`; кнопки громкости/Home приходят как evdev-клавиши и маппятся Openbox (`rc.xml`) в `volume-key.sh`/`camera-stop.sh`.
- «Странные» значения `temp`/`current` на 1 ГБ устройстве — вопрос калибровки/драйвера, а не установщика; для жалоб прикладывайте `ls /sys/class/power_supply/` и `cat /sys/class/power_supply/battery/*`.

### 14.11. USB gadget / USB-сеть (`usb0`)

- В SoC есть USB device controller `20c100000.usbdev` (DWC2 UDC). На холодной загрузке initramfs (`init_functions.sh`, `setup_usb_network`) монтирует configfs, создаёт gadget (NCM/RNDIS), функцию `usb0`, привязывает UDC и запускает `unudhcpd` (устройству `172.16.42.1/24`). После `switch_root` эта configfs-конфигурация остаётся живой в установленной системе.
- В системе `ipad-usb0-net.service` выполняет `/usr/local/sbin/ipad-usb0-net.sh`: `ip link set usb0 up`, `ip addr replace 172.16.42.1/24 dev usb0`, удаляет default-маршрут через `172.16.42.2` (чтобы USB-сеть не перехватывала интернет). NetworkManager не трогает `usb0` (`unmanaged-usb0.conf`), чтобы не конфликтовать.
- `ipad-usb-keepalive.service` выключает autosuspend для USB-устройств и `20c100000.usbdev`, иначе возможны обрывы Wi-Fi HSIC и USB-сети.
- На хосте: NCM `05ac:4142` или RNDIS `0525:a4a2`; хост получает `172.16.42.2/24` (вручную или через DHCP/NetworkManager). Если gadget не создан (например, после kexec/warm reboot), `usb0` отсутствует — нужна холодная загрузка через DFU + `boot_arch.sh`.
- Внутри `boot_arch.sh` хост дополнительно делает best-effort NAT `172.16.42.0/24` в интерфейс с default-маршрутом, чтобы iPad имел выход в сеть через ПК.

### 14.12. Что это значит для отладки

1. **Сначала DTB и порядок загрузки, потом драйвер, потом userspace.** Проверяйте `dmesg` на предмет probe-ошибок (`-ENODEV`, `failed to get`, `Direct firmware load failed`, `failed to request firmware`).
2. **Каждый драйвер имеет свой sysfs/debugfs-интерфейс**: `apple_a7_wlan/parameters/status`, `powervr/parameters/*`, `/sys/kernel/debug/s5l8960x-isp/`, `/sys/class/power_supply/battery`, `/sys/bus/iio/devices`, `/dev/dri`, `/dev/video*`, `/proc/asound`.
3. **Не заменяйте модуль наугад**: `apple_a7_wlan` управляет EHCI/PMU GPIO, `powervr` — power domain `ps_gfx`; неаккуратная выгрузка оставляет железо в промежуточном состоянии до перезагрузки.
4. **После изменения DTB/встроенных драйверов** нужна холодная загрузка (DFU + `boot_arch.sh`); kexec не переинициализирует дисплей и DTB.
