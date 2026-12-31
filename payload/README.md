# payload/ — release assets

This directory is intentionally mostly empty in git. The big files are attached to GitHub Releases and must be downloaded here before running `./install.sh`.

Required files (exact SHA256 in `SHA256SUMS`):

- `rootfs.tar.gz` — sanitized Arch Linux ARM rootfs (~997 MiB)
- `boot.tar.gz` — `Image.gz`, `s5l8960x-j85.dtb`, `initramfs-pmos.cpio.gz`, `initramfs-arch.cpio.gz`
- `overlay.tar.gz` — clean Firefox profile + `usb0.nmconnection` + `unmanaged-usb0.conf`
- `e2fs-bundle.tar.gz` — musl `mke2fs` + shared libraries for the installer initramfs
- `newgpt-head.bin`, `newgpt-tail.bin` — 16 MiB GPT head/tail images (32 GB eMMC layout)

Verify after downloading:

```bash
(cd payload && sha256sum -c SHA256SUMS)
```

No Apple firmware is ever placed here. `scripts/fetch-firmware.sh` downloads the iOS 10.3.3 (14G60) components into `../firmware/ipad4,4_10.3.3_14G60/`, which is ignored by git.
