# Железо iPad mini 2 Wi-Fi (iPad4,4 / j85ap) и статус поддержки

Документ фиксирует, что уже работает на реальном устройстве, на какие драйверы/узлы опирается поддержка и какие ограничения нужно знать, прежде чем менять систему.

## 1. Платформа

| Параметр | Значение |
|---|---|
| Модель | iPad mini 2 Wi-Fi (`iPad4,4`, board `j85ap`) |
| SoC | Apple A7 `s5l8960x`, CPID `0x8960`, 2 ядра Cyclone до 1.296 ГГц |
| RAM | 1 ГБ (доступно ~928 МиБ) |
| eMMC | 32 ГБ (`/dev/asp0n1`, ровно 32 000 000 000 байт) |
| Экран | 1536×2048, 32 bpp, панель портретная, рабочий стол повёрнут в ландшафт 2048×1536 |
| GPU | PowerVR A7 (серия Rogue), драйвер `powervr` |
| Wi-Fi | Broadcom BCM43241 по HSIC (`apple_a7_wlan` + `brcmfmac`) |
| USB | USB gadget NCM/RNDIS (`usb0`, `172.16.42.1/24`) |
| Звук | CS42L81 / `iPad mini Headset`, jack-детект `spi1.0-jack` |
| Камеры | `t8010_isp`: `/dev/video0` задняя, `/dev/video1` передняя |
| Bluetooth | `hci0` присутствует |
| Датчики | акселерометр/гироскоп/магнитометр через `iio-sensor-proxy`, ALS ct819 |
| Батарея | `/sys/class/power_supply/battery` (`capacity`, `status`) |
| Кнопки | громкость (`XF86Audio*`), Home (`XF86HomePage`) |

## 2. Матрица поддержки

| Подсистема | Статус | Где настраивается |
|---|---|---|
| Загрузка DFU → checkm8 → m1n1 → Linux | работает | `scripts/boot_m1n1.sh`, `scripts/checkm8.sh` |
| Установка с нуля (`install.sh`) | работает, проверено на устройстве | `install.sh`, `initramfs/install_init.sh` |
| Загрузка установленной системы по USB | работает | `scripts/boot_arch.sh` |
| SSH по USB `root@172.16.42.1` | работает | `ipad-usb0-net.service`, `sshd` |
| LXQt + Openbox + масштаб 1.5 | работает | `system/home/user/.xinitrc`, `system/etc/environment` |
| Onboard (экранная клавиатура) | работает, auto-show/docking | `onboard-start.sh`, `onboard.desktop` |
| Тачскрин | работает | Xorg `libinput`, `40-touchscreen.conf` |
| Автоповорот экрана + тачскрина | работает | `ipad-autorotate.service`, `ipad-autorotate.sh` |
| Wi-Fi | работает (после `apple-a7-wifi.service`) | `a7-wifi-up.sh`, NetworkManager |
| Звук | воспроизведение работает; jack-детект есть | ALSA/PipeWire, DTB |
| Автопереключение на наушники | не настроено | PipeWire/WirePlumber |
| Задняя/передняя камеры | работают через `t8010_isp` + `mpv` | `ipad-camera.sh`, `ipad_camera` desktop |
| GPU PowerVR | работает через Mesa/Zink, OpenGL 2.1 / GLES 3.0 | Xorg modesetting/glamor, драйвер `powervr` |
| Аппаратное декодирование видео | не используется; H.264 720p идёт программно | Firefox настройки |
| Bluetooth | `hci0` есть | ядро/прошивка |
| zram + swapfile | работают | `zram-generator.conf`, `/swapfile` |
| earlyoom | работает | `earlyoom.service` |
| kexec-перезагрузка | частично: дисплей/DTB не переинициализируются | см. ограничения |
| Холодная загрузка через ПК/DFU | работает | `boot_arch.sh` |

## 3. Особенности драйверов и устройств

### 3.1. Дисплей и GPU

- Ядро использует framebuffer `0x83d000000` (1536×2048, stride `0x1800`) и драйвер `powervr`.
- Xorg работает через `modesetting` на `/dev/dri/card1` с `glamor` и Zink; в логе ядра возможно предупреждение `Running on unsupported hardware; you may encounter bugs!` — это нормально для данной сборки.
- Поворот экрана выполняется в `.xinitrc` (`xrandr --rotate left`) и сервисом автоповорота; без поворота панель портретная.
- `picom` удалён/отключён для экономии памяти; вместо него включён `TearFree=true` (`PageFlip=false`) в `20-modesetting.conf` — Xorg использует shadow-буфер и обновляет кадр по vblank, что убирает разрывы изображения (tearing) при повёрнутой на 90° панели. `TearFree` немного нагружает CPU/RAM, но на 1 ГБ это дешевле отдельного композитора.

### 3.2. Тачскрин и автоповорот

- Тачскрин: `iPad4,4 Touchscreen`, libinput. Матрица калибровки для ландшафта: `0 -1 1 1 0 0 0 0 1`.
- `ipad-autorotate.sh` запускается от root (`ipad-autorotate.service`), потому что `monitor-sensor` требует claim сенсора (polkit для startx-сессии не срабатывает).
- При смене ориентации скрипт меняет `xrandr --rotate` и `libinput Calibration Matrix` **только** у тачскрина; внешний указатель/мышь не изменяются.
- Ручная проверка: `/home/user/.local/bin/ipad-autorotate.sh --set left-up|right-up|normal|bottom-up`.

### 3.3. Wi-Fi BCM43241 (HSIC)

- `a7-wifi-up.sh` загружает транспорт `apple_a7_wlan` с `confirm_native=1 keep_active=1`, ждёт `session_active=Y`, выставляет `brcmfmac hsic_bind=1` и привязывает USB-устройство `0a5c:bd1c`/`0a5c:bd21` к `brcmfmac`.
- Если Wi-Fi не поднялся, смотрите:
  ```bash
  systemctl status apple-a7-wifi
  cat /sys/module/apple_a7_wlan/parameters/status
  dmesg | grep -iE 'brcmfmac|apple_a7_wlan|hsic'
  ```
- Профили Wi-Fi пользователей в образ не входят. Подключение — через `nm-applet` (есть в `.xinitrc`) или `nmcli device wifi connect ...`.

### 3.4. USB gadget сеть

- В установленной системе `usb0` поднимает `ipad-usb0-net.service` (`172.16.42.1/24`), а NetworkManager его игнорирует (`unmanaged-usb0.conf`).
- `usb0.nmconnection` лежит в overlay как совместимый профиль; если переключить `usb0` в managed, нужно проверить, что адрес и маршрут не конфликтуют с `ipad-usb0-net.service`.
- На хосте интерфейс появляется как USB NCM (`05ac:4142`) или RNDIS (`0525:a4a2`), хост получает `172.16.42.2/24`.

### 3.5. Звук

- Карта `iPad mini Headset`, playback/capture; маршрут `Headphones -> HPOUT`.
- Jack-детект зарегистрирован в DTB (IRQ CS42L81, GPIO 13).
- По умолчанию sink — `platform-sound-speakers`; автоматическое переключение PipeWire на наушники не настроено.
- Громкость кнопками идёт через `wpctl` (`volume-key.sh`), для этого пользователь должен быть в аудио-сессии (`XDG_RUNTIME_DIR=/run/user/1000`).

### 3.6. Камеры

- Модули `mc`, `videodev`, `v4l2-dv-timings`, `videobuf2-*`, `t8010_isp`; `t8010_isp` грузится через `/etc/modules-load.d/ipad-camera.conf`.
- `/dev/video0` — задняя, `/dev/video1` — передняя.
- `ipad-camera.sh` запускает `mpv` с V4L2 (nv12, 1280×720@30); повторный запуск/кнопка Home закрывает окно; `camera-stop.sh` останавливает процесс.
- Проверка: `ls -l /dev/video*`, `dmesg | grep -i t8010`.

### 3.7. Память и производительность

- 1 ГБ RAM — главное ограничение. Firefox с несколькими процессами легко съедает 500–800 МиБ, поэтому:
  - включены zram (1.7 ГиБ, zstd) и `/swapfile` 2 ГиБ;
  - `earlyoom` убивает в первую очередь Firefox/Web Content;
  - Firefox ограничен 1 content-процессом, software WebRender, без HTTP/3, AV1, VP9, WebM;
  - не держите несколько браузеров одновременно; для лёгких сайтов можно использовать более лёгкий браузер, но в образе оставлен Firefox.
- `journald` volatile и отключённый coredump экономят flash/RAM, но усложняют разбор падений после перезагрузки.
- CPU governor в рантайме может быть `performance` (1.296 ГГц); закрепление через systemd не сделано — possible TODO.

### 3.8. kexec и перезагрузка

- kexec-перезагрузка работает как warm reboot, но **не переинициализирует дисплей** (ошибка `adbe-h4 0x1802`, красный экран simpledrm) и не применяет новый DTB.
- Для смены DTB/ядра нужна холодная загрузка через ПК/DFU (`scripts/boot_arch.sh`).
- Обычная перезагрузка (`reboot`) может отличаться от холодного старта; при проблемах с экраном/DTB используйте DFU-загрузку.

## 4. Сеть и YouTube (важный практический нюанс)

В системе есть `zapret` (nfqws + nftables, hostlist YouTube/Google). Он помогает при SNI/DPI-блокировках, но:

- если провайдер блокирует конкретный IP-диапазон CDN по TLS, zapret не помогает;
- DNS мобильного/домашнего провайдера может не резолвить YouTube — помогает указание публичного DNS в профиле NetworkManager;
- не стоит зашивать в образ конкретные Wi-Fi-профили или DNS под одного провайдера.

Это не часть ядра/драйверов; сервис можно отключить (`systemctl disable --now zapret`) или заменить стратегию в `/opt/zapret/config`.

## 5. Что не входит в репозиторий

- Исходники ядра и DTB (в репо только готовые `kernel/Image.gz`, `kernel/s5l8960x-j85.dtb` и `initramfs-*.cpio.gz`). Для изменения ядра/DTB нужны исходные деревья OrchardLinux/HoolockLinux и патчи, использованные при сборке; это одно из направлений развития проекта (см. `docs/ROADMAP.md`).
- Apple-прошивка (iBSS/iBEC/DeviceTree/IM4M/trustcache) — скачивается `scripts/fetch-firmware.sh`.
- `payload/rootfs.tar.gz` — лежит в GitHub Releases, не в git.
- Полный дамп eMMC и пользовательские данные — никогда не коммитить.

## 6. Проверка на реальном устройстве

Краткий чек-лист после изменений (подробнее — `docs/TESTING.md`):

```bash
# на iPad по SSH
systemctl is-system-running            # ожидается running (или degraded только из-за старых ошибок)
systemctl --failed
systemctl is-active sshd NetworkManager apple-a7-wifi ipad-usb0-net ipad-autorotate
ip -br addr                            # usb0 172.16.42.1/24, wlan0 после подключения
ls -l /dev/dri /dev/video* /dev/zram0
swapon --show
ps -eo pid,user,args | grep -E 'Xorg|startlxqt|openbox|onboard' | grep -v grep
xrandr --query | head
aplay -l
```

Если меняли только скрипты установки — достаточно `bash -n`, QEMU-проверки `install_init.sh`, `checkm8-mock.sh` и dry-run; если меняли `install_init.sh`/rootfs — нужна реальная чистая установка с проверкой первого старта до SSH и рабочего стола.
