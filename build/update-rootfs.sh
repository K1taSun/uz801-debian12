#!/bin/bash
# Raises a slim UZ801 rootfs tree (a copy!): Debian updates, kernel, network permissions, current scripts.
#   update-rootfs.sh ROOTFS_DIR PACKAGE_DIR [KERNEL.tar.gz from package612.sh]
# Run as root in a Linux container with arm64 emulation and internet access.
set -euo pipefail
R=$(cd "${1:?rootfs directory}" && pwd); N=$(cd "${2:?package directory}" && pwd); K=${3:-}
[ "$R" != / ] && [ -f "$R/etc/debian_version" ] && [ -L "$R/lib" ] || { echo "$R is not a copy of a rootfs" >&2; exit 1; }
log() { echo "== $*"; }
c() { LC_ALL=C DEBIAN_FRONTEND=noninteractive chroot "$R" "$@"; }
cleanup() {
    for d in dev sys proc; do while mountpoint -q "$R/$d"; do umount -l "$R/$d"; done; done
    rm -f "${R:?}/usr/sbin/policy-rc.d"
    [ ! -f "$R/../resolv.orig" ] || mv "$R/../resolv.orig" "$R/etc/resolv.conf"
}
trap cleanup EXIT
cp -a "$R/etc/resolv.conf" "$R/../resolv.orig"
cat /etc/resolv.conf > "$R/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' > "$R/usr/sbin/policy-rc.d"; chmod 755 "$R/usr/sbin/policy-rc.d"
mount -t proc proc "$R/proc"; mount -t sysfs -o ro sysfs "$R/sys"; mount --bind /dev "$R/dev"

log "hold: packages whose files OpenStick replaced with newer ones (an update would mix versions and could break LTE)"
c apt-mark hold libqmi-glib5 libqmi-proxy libqmi-utils libmbim-glib4 libmbim-proxy libqrtr-glib0 libqrtr1 qrtr-tools >/dev/null

log "Debian updates and libpam-cap"
c apt-get update -qq
c apt-get -y -qq -o Dpkg::Options::=--force-confold upgrade
c apt-get -y -qq install libpam-cap >/dev/null

log "Wi-Fi country rules signed by the kernel developers: our kernel does not know the Debian key"
c update-alternatives --set regulatory.db /lib/firmware/regulatory.db-upstream >/dev/null

log "leftovers: package entry of kernel 6.7 (its files are gone), empty logs"
OLDK=$(c dpkg-query -W -f '${db:Status-Status} ${Package}\n' 'linux-image-6.7*' 2>/dev/null | awk '$1=="installed"{print $2}' || true) # nothing to find in an image that was already updated
# shellcheck disable=SC2086
[ -z "$OLDK" ] || c dpkg --purge --force-hold $OLDK >/dev/null
rm -rf "$R"/var/log/runit "$R"/var/log/audit-upgrade.*
rm -f "$R/home/user/.ssh/.gitkeep"

if [ -n "$K" ]; then
    V=$(tar -tzf "$K" | sed -n 's,^boot/config-,,p')
    log "kernel $V (modules of the previous one stay for rescue/)"
    rm -rf "$R/usr/lib/modules/${V:?}" # a rebuild of the same version must not leave old modules
    tar -xzf "$K" -C "$R" --no-same-owner --no-overwrite-dir
    find "$R/boot" -type f ! -name "config-$V" -delete
    c depmod "$V"
fi

log "scripts, settings, PAM"
bash "$N/install-scripts.sh" "$R"
c pam-auth-update --package
grep -q pam_cap "$R/etc/pam.d/common-auth"

log "final cleaning"
c apt-get check -qq; [ -z "$(c dpkg --audit)" ]
cd "$R"
rm -rf var/lib/apt/lists/* var/cache/apt/*.bin var/cache/debconf/*-old var/lib/dpkg/*-old var/tmp/* tmp/* run/*
APT=$(awk -F: '$1=="_apt"{print $3}' etc/passwd)
install -d -m 755 var/lib/apt/lists var/cache/apt/archives
install -d -m 700 -o "$APT" -g 0 var/lib/apt/lists/partial var/cache/apt/archives/partial
find var/cache/apt/archives -name '*.deb' -delete
find var/log -type f -exec truncate -s 0 {} +
for f in passwd shadow group gshadow; do cp -p "etc/$f" "etc/$f-"; done
date -u +%Y-%m-%dT%H:%M:%SZ > var/lib/uz801-firstboot/pending
cd /; cleanup; trap - EXIT
echo "packages: $(grep -c '^Status: .* ok installed' "$R/var/lib/dpkg/status"), used: $(du -sm "$R" | cut -f1) MB"
