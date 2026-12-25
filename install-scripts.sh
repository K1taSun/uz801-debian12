#!/bin/bash
# Installs the uz801 scripts into a system.
#   sudo bash install-scripts.sh        on a running modem: rootfs-overlay only
#   install-scripts.sh ROOTFS_DIR       when building an image (as root): rootfs-config too
set -euo pipefail
R=${1:-/}; R=${R%/}
P=$(cd "$(dirname "$0")" && pwd)
[ "$(id -u)" = 0 ] || { echo "run as root (sudo)" >&2; exit 1; }
[ -f "$R/etc/debian_version" ] && [ -d "$R/usr/local/lib/hardening-2026" ] || { echo "${R:-/} is not a UZ801 system" >&2; exit 1; }

copy() { # copy DIR : modes are set here, because a checkout on Windows does not keep them
    local f m
    while IFS= read -r f; do
        case "$f" in
            etc/iptables/*) m=640 ;;
            */lib-hardening.sh) m=644 ;; # sourced, not run
            usr/local/*|etc/NetworkManager/dispatcher.d/*) m=755 ;;
            etc/sudoers.d/*) m=440 ;;
            etc/default/uz801-zram) m=644; [ -n "$R" ] || [ ! -e "/$f" ] || continue ;; # own zram settings stay
            *) m=644 ;;
        esac
        install -D -m "$m" -o 0 -g 0 "$1/$f" "$R/$f"
    done < <(cd "$1" && find . -type f | sed 's,^\./,,')
}
[ -z "$R" ] || copy "$P/rootfs-config" # firewall, SSH, DNS, sysctl: only for a new image, a running modem keeps its own
copy "$P/rootfs-overlay"
install -d -m 755 "$R/etc/systemd/system/swap.target.wants"
ln -sfn ../uz801-zram.service "$R/etc/systemd/system/swap.target.wants/uz801-zram.service"
# "netdev" may manage LTE and Wi-Fi without a password
chroot "${R:-/}" sh -c 'getent group netdev >/dev/null || groupadd -r netdev; usermod -aG netdev user; /usr/local/sbin/uz801-netcaps'
# in an image zram comes up at the first boot; on a running modem it is started right away
if [ -z "$R" ]; then
    systemctl daemon-reload
    systemd-tmpfiles --create /etc/tmpfiles.d/uz801-network.conf
    udevadm control --reload; udevadm trigger --subsystem-match=wwan --subsystem-match=misc
    [ -e /usr/share/pam-configs/capability ] || echo "ip, iw, iptables and uz801-net without sudo need a new image (package libpam-cap)."
    systemctl restart uz801-zram.service || echo "WARNING: zram did not start - check: journalctl -u uz801-zram" >&2
fi
echo "Installed."
