# Third-party licenses

This directory collects license texts for components that are redistributed
inside the installer archive or runtime release assets. See `../NOTICE.md` for
the component-to-file mapping and upstream project URLs.

| File | Component |
|---|---|
| `m1n1-LICENSE.txt` | Asahi Linux m1n1 (MIT) |
| `m1n1-3rdparty/` | third-party licenses of code linked into m1n1 |
| `gaster-worker-LICENSE.txt` | OrchardLinux/HoolockLinux gaster tools (Apache-2.0) |
| `libirecovery-COPYING.txt` | libimobiledevice / libirecovery (LGPL-2.1) |
| `HoolockLinux-remote_boot-LICENSE.txt` | HoolockLinux/remote_boot data files (BSD-3-Clause) |

Python packages bundled in `tools/pylibs/` carry their own license files in
their `.dist-info/` directories.

Components whose license texts are not duplicated here (BusyBox, musl,
e2fsprogs, Linux kernel, postmarketOS initramfs, Arch Linux ARM packages,
Firefox, LXQt, etc.) remain under their respective upstream licenses; full
texts for rootfs packages are shipped inside `payload/rootfs.tar.gz`, and
upstream texts are available from the projects listed in `NOTICE.md`.
