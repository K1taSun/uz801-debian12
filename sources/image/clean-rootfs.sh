#!/bin/bash
# Cleans a dumped UZ801 rootfs tree of the data of one device and its owner,
# then installs the first-boot files (install-scripts.sh).
#   clean-rootfs.sh ROOTFS_DIR
# Run as root in a Linux container (keeps owners and modes).
set -euo pipefail
R=${1:?rootfs directory}
P=$(cd "$(dirname "$0")/../.." && pwd)
[ -L "$R/lib" ] && [ "$(readlink "$R/lib")" = usr/lib ] || { echo "$R/lib is not a symlink to usr/lib" >&2; exit 1; }
[ -f "$R/etc/debian_version" ] || { echo "$R is not Debian" >&2; exit 1; }
cd "$R"
log() { echo "cleaning: $*"; }

# host identity
rm -f etc/ssh/ssh_host_*
: > etc/machine-id; chmod 444 etc/machine-id
rm -f var/lib/systemd/random-seed var/lib/systemd/credential.secret
log "SSH host keys, machine-id, random-seed"

# access and passwords
rm -f etc/sudoers.d/90-hardening-temp
sed -i -E 's/^(user):[^:]*:/\1:*:/; s/^(root):[^:]*:/\1:*:/' etc/shadow
grep -qE '^user:\*:' etc/shadow && grep -qE '^root:\*:' etc/shadow
rm -f home/user/.ssh/authorized_keys home/user/.ssh/known_hosts root/.ssh/*
log "temporary sudo, user/root passwords (set again by password-login.sh), SSH keys"

# network: saved client networks, passwords, leases, statistics
find etc/NetworkManager/system-connections -type f ! -name 'hotspot.nmconnection' ! -name 'lte.nmconnection' \
    ! -name 'usb.nmconnection' -print -delete
F=etc/NetworkManager/system-connections/hotspot.nmconnection
sed -i -e 's/^ssid=.*/ssid=WLAN-0000/' -e 's/^psk=.*/psk=set-on-first-boot/' "$F"
# wcn36xx: without an explicit channel wpa_supplicant does not start the AP ("Failed to start AP functionality")
grep -q '^channel=' "$F" || sed -i '/^\[wifi\]$/a channel=6' "$F"
sed -i '/^pin=/d' etc/NetworkManager/system-connections/lte.nmconnection
sed -i '/^timestamp=/d' etc/NetworkManager/system-connections/*.nmconnection
chmod 600 etc/NetworkManager/system-connections/*
rm -rf var/lib/NetworkManager/*
: > var/lib/misc/dnsmasq.leases
rm -f var/lib/vnstat/*
log "NetworkManager: only hotspot/lte/usb, no passwords or history"

# private files of user and root
rm -rf home/user/.bash_history home/user/.lesshst home/user/hotspot-password.txt \
       home/user/hardening-2026 home/user/.sudo_as_admin_successful
rm -rf root/.bash_history root/.lesshst root/.wget-hsts root/.cache root/.local \
       root/hotspot.nmconnection root/usb.nmconnection root/rules.v4.*
log "home directories"

# logs, temporary files, device state
find var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
find var/log -type f -exec truncate -s 0 {} +
rm -rf var/tmp/* var/tmp/.[!.]* tmp/* var/backups/*.gz
rm -f var/lib/hardening-2026/kmods.trying var/lib/hardening-2026/kmods.disabled-*
rm -rf var/lib/hardening-2026/kmods-history/* var/lib/hardening-2026/backup-*
rm -rf var/lib/uz801-firstboot var/lib/uz801-modem-fw
APT=$(awk -F: '$1=="_apt"{print $3}' etc/passwd)
install -d -m 0755 var/cache/apt/archives var/lib/apt/lists
install -d -m 0700 -o "$APT" -g 0 var/cache/apt/archives/partial var/lib/apt/lists/partial
log "logs, temporary directories, guard markers"

# first boot
bash "$P/install-scripts.sh" "$PWD"
install -d -m 0755 etc/systemd/system/sysinit.target.wants
ln -sfn ../uz801-firstboot.service etc/systemd/system/sysinit.target.wants/uz801-firstboot.service
install -d -m 0700 var/lib/uz801-firstboot
date -u +%Y-%m-%dT%H:%M:%SZ > var/lib/uz801-firstboot/pending
log "uz801-firstboot enabled"
