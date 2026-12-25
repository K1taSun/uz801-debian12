#!/bin/bash
# strip-firmware.sh ROOTFS_DIR : removes the closed firmware (LTE, Wi-Fi) from a rootfs copy. Users take it from their own modem.
set -euo pipefail
F=${1:?rootfs directory}/usr/lib/firmware
[ "$1" != / ] && [ -d "$F" ]
rm -rf "$F"/modem.* "$F"/mba.mbn "$F"/mcfg_sw.mbn "$F"/wcnss.* "$F"/wlan
ls "$F"
