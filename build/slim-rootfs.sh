#!/bin/bash
# Slims a UZ801 rootfs tree (a copy!) and removes leftovers of private data.
#   slim-rootfs.sh ROOTFS_DIR PACKAGE_DIR
# Run as root in a Linux container with arm64 emulation and internet access. Next step: update-rootfs.sh.
set -euo pipefail
R=$(cd "${1:?rootfs directory}" && pwd); N=$(cd "${2:?package directory}" && pwd)
[ "$R" != / ] && [ -f "$R/etc/debian_version" ] && [ -L "$R/lib" ] || { echo "$R is not a copy of a rootfs" >&2; exit 1; }
log() { echo "== $*"; }
c() { LC_ALL=C DEBIAN_FRONTEND=noninteractive chroot "$R" "$@"; }

mount_all() {
    mountpoint -q "$R/proc" || mount -t proc proc "$R/proc"
    mountpoint -q "$R/sys" || mount -t sysfs -o ro sysfs "$R/sys"
    mountpoint -q "$R/dev" || mount --bind /dev "$R/dev"
}
cleanup() {
    for d in dev sys proc; do while mountpoint -q "$R/$d"; do umount -l "$R/$d"; done; done
    rm -f "${R:?}/usr/sbin/policy-rc.d"
    [ ! -f "$R/../resolv.orig" ] || cp "$R/../resolv.orig" "$R/etc/resolv.conf"
}
trap cleanup EXIT
[ -f "$R/../resolv.orig" ] || cp "$R/etc/resolv.conf" "$R/../resolv.orig"
cat /etc/resolv.conf > "$R/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' > "$R/usr/sbin/policy-rc.d"; chmod 755 "$R/usr/sbin/policy-rc.d"
mount_all

log "modes of system directories (777 in the old image)"
chmod 755 "$R/etc" "$R/etc/systemd" "$R/etc/systemd/system" "$R/usr" "$R/usr/local" "$R/usr/local/sbin"

log "settings from Mobian packages that the USB network and the modem depend on"
cp "$R/usr/lib/udev/rules.d/90-nm-gadget-managed.rules" "$R/etc/udev/rules.d/90-uz801-gadget-managed.rules"
mkdir -p "$R/etc/systemd/system/ModemManager.service.d"
cp "$R/usr/lib/systemd/system/ModemManager.service.d/mobile-tweaks.conf" "$R/etc/systemd/system/ModemManager.service.d/10-uz801.conf"
cp "$R/etc/systemd/logind.conf.d/ignore-power-key.conf" "$R/etc/systemd/logind.conf.d/10-uz801.conf"

log "dpkg and apt: no documentation, translations, hwdb or cache"
cat > "$R/etc/dpkg/dpkg.cfg.d/90-uz801-minimal" <<'X'
path-exclude=/usr/share/doc/*
path-include=/usr/share/doc/*/copyright
path-exclude=/usr/share/man/*
path-exclude=/usr/share/info/*
path-exclude=/usr/share/lintian/*
path-exclude=/usr/share/locale/*
path-include=/usr/share/locale/locale.alias
path-exclude=/lib/udev/hwdb.d/*
path-exclude=/usr/lib/udev/hwdb.d/*
path-exclude=/usr/share/zoneinfo/right/*
X
cat > "$R/etc/apt/apt.conf.d/90uz801-minimal" <<'X'
Dir::Cache::pkgcache "";
Dir::Cache::srcpkgcache "";
Acquire::GzipIndexes "true";
Acquire::Languages "none";
APT::Install-Recommends "false";
APT::Install-Suggests "false";
X
rm -f "$R"/etc/apt/sources.list.d/mobian.list.disabled "$R"/etc/apt/preferences.d/00-mobian-priority "$R"/etc/apt/trusted.gpg.d/mobian.gpg
rm -rf "${R:?}"/var/lib/apt/lists/* "${R:?}"/var/cache/apt/*.bin

log "updates and replacing usrmerge -> usr-is-merged"
c apt-get update -qq
c apt-get -y -qq -o Dpkg::Options::=--force-confold upgrade
c apt-get -y -qq install usr-is-merged usrmerge-

log "removing packages that are not on the list"
KEEP="apt systemd systemd-sysv systemd-timesyncd udev dbus libpam-systemd polkitd
 network-manager modemmanager libqmi-utils rmtfs qrtr-tools wpasupplicant wireless-regdb iw
 dnsmasq dns-root-data stubby iptables iptables-persistent netfilter-persistent
 openssh-server openssh-client openssl ca-certificates curl sudo unattended-upgrades
 iproute2 iputils-ping procps kmod e2fsprogs nano less tzdata logrotate netbase adduser login passwd
 debian-archive-keyring gpgv libconfig9 usr-is-merged media-types"
REQ=$(awk -v RS= '/\nPriority: required/ && /\nStatus: [^\n]* installed/{print $2}' "$R/var/lib/dpkg/status")
c apt-mark showmanual > /tmp/manual
# shellcheck disable=SC2046
c apt-mark auto $(cat /tmp/manual) >/dev/null
# shellcheck disable=SC2086
c apt-mark manual $KEEP $REQ >/dev/null
c apt-mark auto usrmerge >/dev/null 2>&1 || true
O="-o APT::Autoremove::RecommendsImportant=false -o APT::Autoremove::SuggestsImportant=false"
# shellcheck disable=SC2086
c apt-get -s $O autoremove --purge | awk '$1=="Purg"{print $2}' | sort > /tmp/removing
for p in $KEEP libqmi-glib5 libmbim-glib4 libqrtr1; do ! grep -qx "$p" /tmp/removing || { echo "ERROR: apt wants to remove $p" >&2; exit 1; }; done
echo "to remove: $(wc -l < /tmp/removing)"
# shellcheck disable=SC2086
c apt-get -y -qq $O autoremove --purge >/tmp/purge.log 2>&1 || { tail -30 /tmp/purge.log; exit 1; }
RC=$(c dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' | awk '$1=="rc"{print $2}')
# shellcheck disable=SC2086
[ -z "$RC" ] || c dpkg --purge $RC >/dev/null 2>&1
c apt-get check -qq
[ -z "$(c dpkg --audit)" ]
c ldconfig

log "files outside packages"
cd "$R"
find usr/share/doc -type f ! -name copyright -delete; find usr/share/doc -type l -delete
rm -rf usr/share/man usr/share/info usr/share/lintian usr/share/locale usr/share/i18n usr/share/gir-1.0 usr/include \
    usr/lib/udev/hwdb.d usr/lib/udev/hwdb.bin usr/share/zoneinfo/right usr/lib/locale/locale-archive \
    usr/local/include usr/local/share/man usr/local/share/gpsd usr/local/lib/cmake usr/local/lib/pkgconfig \
    usr/lib/python3/dist-packages/gps usr/share/mobile-tweaks-common
rm -f usr/local/man usr/local/bin/{bettercap,cgps,gegps,gps2udp,gpscat,gpscsv,gpsctl,gpsdecode,gpsfake,gpsmon,gpspipe,gpsplot,gpsprof,gpsrinex,gpssubframe,gpxlogger,lcdgps,ntpshmmon,ppscheck,ubxtool,xgps,xgpsspeed,zerk} \
    usr/local/sbin/gpsdctl usr/local/lib/libgps* usr/local/lib/*.a usr/local/lib/*.la usr/bin/qemu-aarch64-static \
    usr/local/bin/resize_fs.sh etc/systemd/system/resize_fs.service etc/dnsmasq.conf.dpkg-dist etc/fstab.* etc/default/iperf3
find usr/local/bin -name 'gadget-*' -delete; rm -f usr/local/bin/show-gadgets usr/local/bin/show-udcs
find usr/lib/python3/dist-packages -maxdepth 1 -name 'gps*' -exec rm -rf {} +
# kernel 6.7, kernel copies (the stick boots from the boot partition), video/GPU/audio firmware without drivers in 6.12
rm -rf usr/lib/modules/6.7.0-rc4* usr/lib/linux-image-6.7.0-rc4* usr/lib/firmware/qcom
rm -f usr/lib/firmware/skl_hda_dsp_generic-tplg.bin
find boot -type f ! -name 'config-6.12.121-uz801' -delete
mkdir -p usr/local/share/man usr/share/man

log "leftovers of private data and old deployment tools"
rm -rf var/backups/* var/lib/hardening-2026/{fw-openstick-B08,kmods-history,sbom-cyclonedx.json,last-manifest,packages-removed.txt,confirmed.log,deploy.result,ssh-switch.epoch,capabilities.env} \
    var/lib/hardening-2026/*.bak-* var/log/hardening-2026 home/user/.config
rm -f usr/local/sbin/hardening-rollback usr/local/sbin/hardening-confirm \
    etc/systemd/system/hardening-pending-check.service etc/systemd/system/sysinit.target.wants/hardening-pending-check.service
# root without a password had change date 0 = "password expired": PAM then rejected chfn and broke installs of packages
# that create accounts (e.g. vnstat). Root login is still impossible ("*").
sed -i -E "s/^(root:[*!]+):0:/\1:$(($(date +%s) / 86400)):/" etc/shadow
# account left by the removed tor package
sed -i '/^debian-tor:/d' etc/passwd etc/shadow etc/group etc/gshadow
cp etc/shadow etc/shadow-; cp etc/passwd etc/passwd-; cp etc/group etc/group-; cp etc/gshadow etc/gshadow-
rm -f etc/ssh/ssh_host_* var/lib/systemd/random-seed var/lib/systemd/credential.secret var/lib/dbus/machine-id
: > etc/machine-id; chmod 444 etc/machine-id

log "configuration"
echo 'LANG=C.UTF-8' > etc/default/locale
echo enabled > var/lib/hardening-2026/kmods.enabled # only its existence matters
# the service only waits for shutdown; daily updates are done by the apt timers
rm -f etc/systemd/system/multi-user.target.wants/unattended-upgrades.service

log "uz801 overlay"
bash "$N/install-scripts.sh" "$R"
install -d -m 700 var/lib/uz801-firstboot
date -u +%Y-%m-%dT%H:%M:%SZ > var/lib/uz801-firstboot/pending
install -m 644 -o 1000 -g 1000 /dev/null home/user/.uz801-welcome

log "final cleaning"
rm -rf var/lib/apt/lists/* var/cache/apt/*.bin var/cache/debconf/*-old var/lib/dpkg/*-old var/tmp/* tmp/* var/lib/NetworkManager/* var/lib/systemd/timers/*
APT=$(awk -F: '$1=="_apt"{print $3}' etc/passwd)
install -d -m 755 var/lib/apt/lists var/cache/apt/archives
install -d -m 700 -o "$APT" -g 0 var/lib/apt/lists/partial var/cache/apt/archives/partial
find var/cache/apt/archives -name '*.deb' -delete
find var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
find var/log -type f -exec truncate -s 0 {} +
cd /; cleanup; trap - EXIT
echo "packages: $(grep -c '^Status: install ok installed' "$R/var/lib/dpkg/status"), used: $(du -sm "$R" | cut -f1) MB"
