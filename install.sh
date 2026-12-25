#!/bin/bash
# Installer of the UZ801 Debian 12 image (hardened, kernel 6.12.123-uz801) - Linux.
#
# For a modem that already runs OpenStick / Debian (lk2nd).
#   ./install.sh                       install
#   ./install.sh check                 only check (files, key, modem) - writes nothing
#   KEY=~/.ssh/other.pub ./install.sh
#   YES=1 ./install.sh                 do not ask for YES
#   FASTBOOT=/path/to/fastboot ./install.sh
#
# The package contains no LTE or Wi-Fi firmware: the installer copies it from your modem to the firmware/ folder.
# Needs: fastboot (Debian/Ubuntu: sudo apt install fastboot), sha256sum. Without a udev rule
# run it with sudo - the key is taken from the home directory of the user who called sudo.
set -euo pipefail
CHECK=0
case "${1:-}" in "") ;; check) CHECK=1 ;; *) echo "usage: $0 [check]" >&2; exit 1 ;; esac
ROOT=$(cd "$(dirname "$0")" && pwd)
USERHOME=$HOME
if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then USERHOME=$(getent passwd "$SUDO_USER" | cut -d: -f6); fi
KEY=${KEY:-$USERHOME/.ssh/id_ed25519.pub}
FB=${FASTBOOT:-fastboot}
MODEM_IP=192.168.200.1
STEP=0
STEPS=5
info() { printf '\033[36m[uz801]\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[uz801] %s\033[0m\n' "$*"; }
step() { STEP=$((STEP + 1)); printf '\n\033[32m=== Step %s/%s : %s ===\033[0m\n' "$STEP" "$STEPS" "$*"; }
fail() { printf '\n\033[31m[uz801] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }
fb() { echo "  fastboot $*"; "$FB" "$@" || fail "fastboot $* failed. Do not unplug the modem - run the installer again."; }
ping1() { ping -c 1 -W 1 "$MODEM_IP" >/dev/null 2>&1; }
usb_hint() {
    if command -v lsusb >/dev/null 2>&1; then
        local u
        u=$(lsusb 2>/dev/null || true)
        if grep -qi '18d1:d00d' <<<"$u"; then echo "The modem is in fastboot, but there is no access to USB - run with sudo or add a udev rule."; return; fi
        if grep -qi '1d6b:0104' <<<"$u" || ping1; then echo "The modem booted the normal system, not fastboot. Switch it: ssh -t user@$MODEM_IP \"sudo systemctl reboot bootloader\""; return; fi
        if grep -qiE '05c6:(90b6|f00e|9091)' <<<"$u"; then echo "The modem runs factory Android. This package needs a modem with OpenStick / Debian."; return; fi
    elif ping1; then echo "The modem booted the normal system, not fastboot. Switch it: ssh -t user@$MODEM_IP \"sudo systemctl reboot bootloader\""; return
    fi
    echo "The modem is not visible in fastboot mode. Plug it directly into the computer (no hub) and enter fastboot (README.md, 'Fastboot mode')."
}
fb_serial() { "$FB" devices 2>/dev/null | awk '$2=="fastboot"{print $1; exit}'; }
wait_fb() {
    local i d last=""
    for ((i = 0; i < ${1:-600}; i += 2)); do
        d=$(fb_serial)
        [ -n "$d" ] && { echo "$d"; return 0; }
        if [ $((i % 20)) -eq 0 ]; then
            h=$(usb_hint)
            if [ "$h" != "$last" ]; then warn "$h" >&2; last=$h; elif [ "$i" -gt 0 ]; then echo "  ...waiting for fastboot mode ($i s / ${1:-600} s)" >&2; fi
        fi
        sleep 2
    done
    fail "the modem did not show up in fastboot mode. $(usb_hint)"
}
part_size() { { "$FB" getvar "partition-size:$1" 2>&1 || true; } | sed -n "s/.*partition-size:$1:[[:space:]]*\(0x[0-9a-fA-F]*\).*/\1/p"; }
command -v "$FB" >/dev/null || fail "fastboot not found (Debian/Ubuntu: sudo apt install fastboot)"

# 1. checksums
step "checking the package files"
(cd "$ROOT" && sha256sum -c --quiet SHA256SUMS) \
    || fail "wrong checksum - download the package again"
info "files OK"

# The system image in the package is compressed (gzip).
ROOTFS=$ROOT/images/rootfs.img
if [ ! -f "$ROOTFS" ]; then
    GZ=$ROOT/images/rootfs.img.gz
    [ -s "$GZ" ] || fail "system image missing (images/rootfs.img.gz) - download the package again"
    EXPECTED=$(cut -d' ' -f1 "$ROOT/images/rootfs.img.sha256")
    ROOTFS=$ROOT/work/rootfs.img
    if [ "$CHECK" = 1 ]; then
        info "system image: $GZ, will be unpacked during installation"
    elif mkdir -p "$ROOT/work" && [ -f "$ROOTFS" ] && [ "$(sha256sum "$ROOTFS" | cut -d' ' -f1)" = "$EXPECTED" ]; then
        info "system image already unpacked: $ROOTFS"
    else
        info "unpacking the system image (about 1 minute)"
        gzip -dc "$GZ" > "$ROOTFS" || fail "could not unpack the system image"
        [ "$(sha256sum "$ROOTFS" | cut -d' ' -f1)" = "$EXPECTED" ] || { rm -f "$ROOTFS"; fail "the unpacked system image has a wrong checksum - download the package again"; }
        [ -n "${SUDO_USER:-}" ] && chown -R "$SUDO_USER" "$ROOT/work" 2>/dev/null || true
        info "system image unpacked and verified"
    fi
fi

# 2. SSH key (optional) -> kernel command line in boot.img (offset 64, 512 bytes)
step "SSH key and kernel image"
KT=""; KB=""
if [ -s "$KEY" ]; then
    read -r KT KB _ < "$KEY" || true
    KB=${KB%$'\r'}
    case "$KT" in ssh-ed25519|sk-ssh-ed25519@openssh.com) ;; *) fail "$KEY is not an ed25519 key (new key: ssh-keygen -t ed25519)" ;; esac
    [[ "$KB" =~ ^[A-Za-z0-9+/]+=*$ ]] || fail "invalid public key in $KEY"
    info "SSH key: $KEY - you will be able to log in with it"
else
    warn "key $KEY not found - log in with the password 1234567890 (change forced at the first login)"
fi
WORK=$ROOT/work
mkdir -p "$WORK"
BOOT=$WORK/boot-with-key.img
cp "$ROOT/images/boot-6.12.123-uz801.img" "$BOOT"
[ "$(head -c 8 "$BOOT")" = "ANDROID!" ] || fail "boot.img has no ANDROID! header"
CMD=$(dd if="$BOOT" bs=1 skip=64 count=512 status=none | tr -d '\0' | sed -E 's/ ?uz801\.key=[^ ]*//')
[ -n "$KT" ] && CMD="$CMD uz801.key=$KT,$KB"
[ "${#CMD}" -lt 512 ] || fail "kernel command line too long"
dd if=/dev/zero of="$BOOT" bs=1 seek=64 count=512 conv=notrunc status=none
printf '%s' "$CMD" | dd of="$BOOT" bs=1 seek=64 conv=notrunc status=none
[ -n "${SUDO_USER:-}" ] && chown -R "$SUDO_USER" "$WORK" 2>/dev/null || true
info "kernel image prepared: $BOOT"

# 3. LTE and Wi-Fi firmware from this modem
step "LTE and Wi-Fi firmware from your modem"
FW=$ROOT/firmware/firmware.tar.gz
FW_FILES="modem.mdt mba.mbn wcnss.mdt wlan/prima/WCNSS_qcom_wlan_nv.bin"
fw_ok() { # tar reads the whole archive, so the gzip checksum detects a truncated copy
    local l f
    l=$(tar -tzf "$1" 2>/dev/null) || return 1
    for f in $FW_FILES; do grep -qxF "$f" <<<"$l" || return 1; done
}
if [ "$CHECK" = 1 ]; then
    if fw_ok "$FW"; then info "firmware copy OK: $FW"; else info "no firmware copy - the installer will fetch it from the running modem"; fi
else
    if ping1; then
        command -v ssh >/dev/null || fail "ssh not found (sudo apt install openssh-client)"
        info "copying the firmware from the modem (password of the user account on the modem, if asked)"
        mkdir -p "$ROOT/firmware"
        SSH=(ssh -T); [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ] && SSH=(sudo -u "$SUDO_USER" ssh -T)
        [ -n "$KT" ] && [ "${KEY%.pub}" != "$KEY" ] && [ -s "${KEY%.pub}" ] && SSH+=(-i "${KEY%.pub}")
        "${SSH[@]}" "user@$MODEM_IP" "cd /lib/firmware && for f in $FW_FILES; do [ -s \$f ] || { echo missing \$f >&2; exit 9; }; done; tar -chzf - mba.mbn modem.* wcnss.* wlan/prima/WCNSS_qcom_wlan_nv.bin" > "$FW.new" \
            && fw_ok "$FW.new" || { rm -f "$FW.new"; fail "could not copy the firmware from the modem - nothing was written. Close other SSH windows and try again"; }
        mv "$FW.new" "$FW"
        [ -n "${SUDO_USER:-}" ] && chown -R "$SUDO_USER" "$ROOT/firmware" 2>/dev/null || true
        info "firmware copied: $FW (do not publish this file)"
    elif fw_ok "$FW"; then
        warn "the modem does not answer on the USB network - using the earlier copy: $FW"
        warn "the copy must come from THIS modem"
    else
        fail "no firmware. Boot the modem normally (fastboot reboot), wait until $MODEM_IP answers and run the installer again"
    fi
    # appended after the kernel image: at 16 MiB a 512 B header, then the archive (read by uz801-firmware)
    [ "$(stat -c %s "$BOOT")" -le 16777216 ] || fail "the kernel image is larger than 16 MiB"
    truncate -s $((16777216 + 512)) "$BOOT"
    printf 'UZ801-FIRMWARE-1 %s %s ' "$(stat -c %s "$FW")" "$(sha256sum "$FW" | cut -d' ' -f1)" | dd of="$BOOT" bs=512 seek=32768 conv=notrunc status=none
    cat "$FW" >> "$BOOT"
fi

# 4. device
step "connecting to the modem in fastboot mode"
if [ "$CHECK" = 1 ]; then
    SERIAL=$(fb_serial)
    if [ -z "$SERIAL" ]; then warn "the modem is not in fastboot mode now. $(usb_hint)"; info "CHECK FINISHED: package and key OK, nothing was written."; exit 0; fi
    PV=$(part_size rootfs)
    if [ -n "$PV" ]; then info "modem $SERIAL has the OpenStick layout (rootfs $((PV / 1048576)) MiB) - ready to install"
    else info "modem $SERIAL has no rootfs partition (factory layout) - this package does not support it"; fi
    info "CHECK FINISHED: nothing was written."
    exit 0
fi
warn "Put the modem into fastboot mode (README.md, 'Fastboot mode'). Waiting up to 10 minutes..."
SERIAL=$(wait_fb 600)
info "modem found: $SERIAL"
PV=$(part_size rootfs)
[ -n "$PV" ] || fail "the modem has no rootfs partition (factory Android?) - install OpenStick first"
PB=$(part_size boot)
[ -n "$PB" ] || fail "cannot read the size of the boot partition"
[ "$(stat -c %s "$BOOT")" -le $((PB)) ] || fail "the kernel image with firmware does not fit in the boot partition - nothing was written"
if [ "${YES:-0}" != 1 ]; then
    echo; warn "The installation will overwrite the system on modem $SERIAL."
    read -r -p "Type YES and press Enter to continue: " A
    [ "${A^^}" = YES ] || fail "cancelled - nothing was written"
fi

# 5. rootfs + boot
NEED=$(cat "$ROOT/images/rootfs.size")
[ $((PV)) -ge "$NEED" ] || fail "the rootfs partition ($((PV)) B) is smaller than the file system of the image ($NEED B)"
step "writing the system (3-5 minutes) - DO NOT UNPLUG THE MODEM"
fb -S 200M flash rootfs "$ROOTFS"
fb flash boot "$BOOT"
fb reboot

echo; info "waiting for the first boot of the modem (one extra reboot, up to 5 minutes)..."
UP=0
if command -v ping >/dev/null; then for ((i = 0; i < 100; i++)); do ping1 && { UP=1; break; }; sleep 3; done; fi
KH=$USERHOME/.ssh/known_hosts
if [ -f "$KH" ] && command -v ssh-keygen >/dev/null; then
    ssh-keygen -R "$MODEM_IP" -f "$KH" >/dev/null 2>&1 || true
    [ -n "${SUDO_USER:-}" ] && chown "$SUDO_USER" "$KH" "$KH.old" 2>/dev/null || true
    info "removed the old host key of $MODEM_IP from known_hosts (new system = new key)"
fi
echo
if [ "$UP" = 1 ]; then printf '\033[32m=== DONE - the modem works ===\033[0m\n'
else warn "=== WRITTEN - the modem does not answer yet (the first boot can take longer) ==="; fi
echo
echo "Now log in (over the USB cable):"
echo
echo "    ssh user@$MODEM_IP"
echo
if [ -n "$KT" ]; then echo "  Log in with the SSH key (no password) or with the password 1234567890."; else echo "  Password: 1234567890"; fi
echo "  At the first login the system asks for a password change: type 1234567890,"
echo "  then the new password twice. After that you will see the Wi-Fi name and password."
exit 0
