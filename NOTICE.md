# Third-party components and notices

This project is an installer/glue around existing open-source projects for
Apple A-series devices. It does not claim ownership of the following
components; each remains under its upstream license. This file is a summary,
not legal advice — consult the upstream projects for full license texts.
Collected license copies are in `licenses/` (see `licenses/README.md`).

| Component | Where | Upstream / license (summary) |
|---|---|---|
| **m1n1** | `m1n1/build/m1n1-idevice.macho`, `m1n1/build/monitor-stub.macho`, `m1n1/proxyclient/` | Asahi Linux m1n1 — MIT (`licenses/m1n1-LICENSE.txt`; the proxyclient files retain their SPDX headers). Includes third-party pieces under GPL-2.0/BSD/minlzma/OFL etc. (`licenses/m1n1-3rdparty/`). |
| **libirecovery / irecovery** | `tools/bin/irecovery` | libimobiledevice project — LGPL-2.1-or-later (`licenses/libirecovery-COPYING.txt`). |
| **gaster / gaster-worker** | `tools/bin/gaster`, `tools/bin/gaster-worker` | OrchardLinux/HoolockLinux gaster tools — Apache-2.0 (`licenses/gaster-worker-LICENSE.txt`). `gaster-worker` is the checkm8 worker with `ORCHARD_GASTER_*` timing knobs. |
| **hBootPatcher** | `tools/bin/hBootPatcher` | hBootPatcher (plooshfinder-based iBoot patcher) — see upstream repository for its license. |
| **ipsw** | downloaded at runtime by `scripts/fetch-firmware.sh` into `tools/bin/ipsw` (pinned `blacktop/ipsw` v3.1.763, SHA256 verified) | MIT (see https://github.com/blacktop/ipsw). Not committed to this repository. |
| **BusyBox** | `initramfs/base/bin/busybox`, `payload/rootfs.tar.gz` | BusyBox — GPL-2.0-only (with applet-specific licenses); https://busybox.net/license.html. |
| **e2fsprogs (`mke2fs`)** | `payload/e2fs-bundle.tar.gz` | e2fsprogs — GPL-2.0/LGPL; musl build from postmarketOS/Alpine tooling. Shared libraries: musl (MIT), libuuid/libblkid/libe2p/libext2fs/libcom_err (LGPL-2.0/BSD-style), libeconf (BSD-2-Clause). |
| **Linux kernel** | `kernel/Image.gz`, `payload/boot.tar.gz` | Linux kernel — GPL-2.0-only, built with out-of-tree Apple A7 / iPad mini 2 (j85) support (HoolockLinux / OrchardLinux / project patches). Corresponding source available from the project working tree/upstream repositories. |
| **device tree** | `kernel/s5l8960x-j85.dtb` | Linux kernel (GPL-2.0), same source tree as the kernel. |
| **postmarketOS initramfs** | `initramfs/base/init_functions.sh`, `extract.cpio.lzma`, `kernel/initramfs-pmos.cpio.gz`, `kernel/initramfs-arch.cpio.gz` | postmarketOS initramfs / HoolockLinux fork — GPL-3.0-or-later for pmOS initramfs scripts, plus bundled components under their own licenses. |
| **HoolockLinux remote_boot data** | downloaded at runtime: `im4m/0x8960.im4m`, `empty_trustcache.bin` | HoolockLinux/remote_boot (commit `e254a58`) — data files; upstream license BSD-3-Clause (`licenses/HoolockLinux-remote_boot-LICENSE.txt`). Not committed; fetched and SHA256-verified at runtime. |
| **Arch Linux ARM packages / LXQt / Openbox / Onboard / Firefox / etc.** | `payload/rootfs.tar.gz` | Arch Linux ARM packages under their respective free software licenses (GPL, LGPL, MIT, MPL-2.0, BSD, etc.). Firefox is Mozilla Public License 2.0; uBlock Origin is GPL-3.0-or-later. |
| **Python libs** | `tools/pylibs/` | `requests` (Apache-2.0), `urllib3` (MIT), `idna` (BSD-3-Clause), `certifi` (MPL-2.0), `pyserial` (BSD-3-Clause), `construct` (MIT), `charset_normalizer` (MIT), `remotezip` (MIT). Their dist-info directories include license metadata. |

## Apple firmware

Apple iOS 10.3.3 (14G60) firmware components (iBSS, iBEC, DeviceTree,
BuildManifest/Restore plists, disk images), the iPad restore IPSW, and Apple
trademarks/software are **not** part of this repository or its release assets.
`scripts/fetch-firmware.sh` downloads the public IPSW from Apple's CDN and
extracts/decrypts only the pieces needed for boot on the user's own device.
Users are responsible for complying with Apple's terms and their local laws.

## No warranty

This installer erases the iPad's eMMC and relies on low-level unpublised
hardware interfaces (checkm8, m1n1, custom kernel/device tree). It is provided
"as is", without warranty of any kind; use at your own risk.
