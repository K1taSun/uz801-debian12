# Licenses and file origins

| What | Source | License |
|---|---|---|
| Installers, scripts (`rootfs-overlay/`, `rootfs-config/`, `build/`, `sources/`), documentation | this project | no license granted |
| Linux kernel 6.12.123-uz801 (`images/boot-*.img`) and 6.12.121-uz801 (`images/rescue/`, modules in the system image) | [msm8916-mainline/linux](https://github.com/msm8916-mainline/linux) `v6.12.1-msm8916` plus kernel.org stable patches and, in 6.12.123, the two `bam-dmux` patches in `sources/kernel/` | GPL-2.0 |
| Debian 12 system in `images/rootfs.img.gz` | [OpenStick](https://github.com/OpenStick/OpenStick) plus Debian packages | per package: `/usr/share/doc/*/copyright` in the image; for packages without that file see [metadata.ftp-master.debian.org](https://metadata.ftp-master.debian.org/changelogs/) |

## Not included

This package contains no Qualcomm firmware. The installer copies the LTE and Wi-Fi firmware from the user's own modem to the local `firmware/` folder; do not redistribute it. `fastboot` must be downloaded from Google.

This is an unofficial project, not affiliated with Qualcomm, Google or the modem manufacturer.

## Kernel source (GPL-2.0)

The kernel was built from:

- the `msm8916-mainline/linux` tree, tag `v6.12.1-msm8916`;
- kernel.org stable patches from 6.12.1 to 6.12.123 (to 6.12.121 for the previous kernel, without `CONFIG_EXT4_FS_SECURITY` and the lab options);
- `sources/kernel/bam-dmux-stats.patch`, which makes the LTE driver count traffic, and `sources/kernel/bam-dmux-recover.patch`, which brings LTE back after a missed wakeup (not in the previous kernel);
- the config in `sources/kernel/out-final.config` (fragment: `sources/kernel/uz801-router.fragment`);
- gcc 12 (Debian 12).

The fetch and build scripts are in `sources/kernel/` (`fetch.sh`, `build612.sh`, `package612.sh`). The complete source used for the build is available on request.
