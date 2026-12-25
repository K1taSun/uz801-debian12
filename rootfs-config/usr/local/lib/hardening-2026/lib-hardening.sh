#!/bin/bash
# lib-hardening.sh - shared functions of the hardening-2026 package (UZ801 / MSM8916).
# Included with "source"; do not run it directly.
# shellcheck disable=SC2034  # variables used by the calling scripts

HD_VERSION="2026.12.13"
HD_LIB_DIR="/usr/local/lib/hardening-2026"
HD_STATE_DIR="/var/lib/hardening-2026"
HD_BACKUP_BASE="/var/backups/hardening-2026"
HD_LOG_DIR="/var/log/hardening-2026"

# Network parameters (they match the device's NetworkManager profiles). They can be
# overridden in /etc/default/hardening-2026.
MGMT_IF="usb0"
MGMT_IP="192.168.200.1"
MGMT_NET="192.168.200.0/24"
AP_IF="wlan0"
AP_IP="192.168.100.1"
AP_NET="192.168.100.0/24"
ADMIN_USER="user"
DEADMAN_SECS=120
DISABLE_BLUETOOTH=1
if [ -r /etc/default/hardening-2026 ]; then
    # shellcheck disable=SC1091
    . /etc/default/hardening-2026
fi

# Packages and services that must not be removed or disabled (modem, Wi-Fi, network, access).
HD_PROTECTED_PKGS="rmtfs qrtr-tools libqrtr1 modemmanager libqmi-utils libqmi-proxy libqmi-glib5 \
libmbim-glib4 network-manager wpasupplicant dnsmasq dnsmasq-base openssh-server openssh-client \
systemd systemd-sysv udev dbus logrotate cron libpopt0 iptables netfilter-persistent iptables-persistent sudo \
libconfig9"
HD_PROTECTED_UNITS="rmtfs.service qrtr-ns.service ModemManager.service NetworkManager.service \
wpa_supplicant.service dnsmasq.service systemd-timesyncd.service"

# ---------------------------------------------------------------- logging
hd_ts()   { date '+%Y-%m-%d %H:%M:%S'; }
log()     { printf '[%s] %s\n' "$(hd_ts)" "$*"; }
warn()    { printf '[%s] WARNING: %s\n' "$(hd_ts)" "$*" >&2; }
die()     { printf '[%s] ERROR: %s\n' "$(hd_ts)" "$*" >&2; exit 1; }
need_root() { [ "$(id -u)" -eq 0 ] || die "run as root (sudo)"; }

# ---------------------------------------------------------------- kernel
# hd_kcfg SYMBOL -> y | m | n
hd_kcfg() {
    local sym="$1" cfg="" line
    if [ -r /proc/config.gz ]; then
        line=$(zcat /proc/config.gz 2>/dev/null | grep -E "^CONFIG_${sym}=" || true)
    else
        cfg="/boot/config-$(uname -r)"
        line=$(grep -E "^CONFIG_${sym}=" "$cfg" 2>/dev/null || true)
    fi
    case "$line" in
        *=y) echo y ;;
        *=m) echo m ;;
        *)   echo n ;;
    esac
}

# hd_kfeature SYMBOL MODULE -> 0 if available (built in, or the module is on disk)
hd_kfeature() {
    local v
    v=$(hd_kcfg "$1")
    [ "$v" = y ] && return 0
    # Module: look for the .ko file in modules.dep (works without root and without /sbin in PATH)
    # Kernel module (=m) or one from stage 3 (updates/hardening-2026, built for this kernel)
    if [ "$v" = m ] || grep -q "^updates/hardening-2026/" "/lib/modules/$(uname -r)/modules.dep" 2>/dev/null; then
        grep -qE "/${2//_/[_-]}\.ko(\.[gx]z|\.zst)?:" "/lib/modules/$(uname -r)/modules.dep" 2>/dev/null && return 0
    fi
    return 1
}

hd_yn() { if "$@"; then echo 1; else echo 0; fi; }

# Detects kernel/system capabilities. Result: HAVE_* variables (0/1).
hd_detect_caps() {
    HAVE_NFT=$(hd_yn hd_kfeature NF_TABLES nf_tables)
    HAVE_NFT_CONNLIMIT=$(hd_yn hd_kfeature NFT_CONNLIMIT nft_connlimit)
    HAVE_FLOWTABLE=$(hd_yn hd_kfeature NF_FLOW_TABLE nf_flow_table)
    HAVE_IPT=$(hd_yn hd_kfeature IP_NF_IPTABLES ip_tables)
    HAVE_XT_CONNLIMIT=$(hd_yn hd_kfeature NETFILTER_XT_MATCH_CONNLIMIT xt_connlimit)
    HAVE_XT_LIMIT=$(hd_yn hd_kfeature NETFILTER_XT_MATCH_LIMIT xt_limit)
    HAVE_TCPMSS=$(hd_yn hd_kfeature NETFILTER_XT_TARGET_TCPMSS xt_TCPMSS)
    HAVE_XT_NAT=$(hd_yn hd_kfeature NETFILTER_XT_NAT xt_nat)
    HAVE_SCHED=$(hd_yn hd_kfeature NET_SCHED sch_fq_codel)
    HAVE_CAKE=$(hd_yn hd_kfeature NET_SCH_CAKE sch_cake)
    HAVE_FQ_CODEL=$(hd_yn hd_kfeature NET_SCH_FQ_CODEL sch_fq_codel)
    HAVE_BBR=$(hd_yn hd_kfeature TCP_CONG_BBR tcp_bbr)
    HAVE_WG_KERNEL=$(hd_yn hd_kfeature WIREGUARD wireguard)
    HAVE_TUN=$(hd_yn hd_kfeature TUN tun)
    HAVE_ZRAM=$(hd_yn hd_kfeature ZRAM zram)
    HAVE_ZSWAP=$(hd_yn hd_kfeature ZSWAP zswap)
    HAVE_RPS=$(hd_yn hd_kfeature RPS rps_unused)
    HAVE_XPS=$(hd_yn hd_kfeature XPS xps_unused)
    HAVE_PBR=$(hd_yn hd_kfeature IP_ADVANCED_ROUTER none)
    HAVE_SYNCOOKIES=$(hd_yn hd_kfeature SYN_COOKIES none)
    HAVE_NCM=$(hd_yn hd_kfeature USB_CONFIGFS_NCM usb_f_ncm)
    HAVE_VLAN=$(hd_yn hd_kfeature VLAN_8021Q 8021q)
    HAVE_VXLAN=$(hd_yn hd_kfeature VXLAN vxlan)
    HAVE_GRE=$(hd_yn hd_kfeature NET_IPGRE ip_gre)
    HAVE_ARM_CE=0
    grep -qE '^Features.* aes( |$)' /proc/cpuinfo 2>/dev/null && HAVE_ARM_CE=1
    HAVE_QCE=0
    grep -qE '^driver *: .*qce' /proc/crypto 2>/dev/null && HAVE_QCE=1
    HAVE_WATCHDOG=0
    [ -c /dev/watchdog0 ] && HAVE_WATCHDOG=1
    HAVE_SSH_MLKEM=0; HAVE_SSH_SNTRUP=0
    if command -v ssh >/dev/null 2>&1; then
        ssh -Q kex 2>/dev/null | grep -qx 'mlkem768x25519-sha256' && HAVE_SSH_MLKEM=1
        ssh -Q kex 2>/dev/null | grep -qx 'sntrup761x25519-sha512@openssh.com' && HAVE_SSH_SNTRUP=1
    fi
    HAVE_SOCKET_MAXCONN=0
    # MaxConnectionsPerSource= exists in systemd >= 232; Debian 12 has 252
    [ "$(systemctl --version 2>/dev/null | awk 'NR==1{print $2}')" -ge 232 ] 2>/dev/null && HAVE_SOCKET_MAXCONN=1
}

hd_print_caps() {
    local v
    for v in HAVE_NFT HAVE_NFT_CONNLIMIT HAVE_FLOWTABLE HAVE_IPT HAVE_XT_CONNLIMIT HAVE_XT_LIMIT \
             HAVE_TCPMSS HAVE_XT_NAT HAVE_SCHED HAVE_CAKE HAVE_FQ_CODEL HAVE_BBR HAVE_WG_KERNEL \
             HAVE_TUN HAVE_ZRAM HAVE_ZSWAP HAVE_RPS HAVE_XPS HAVE_PBR HAVE_SYNCOOKIES HAVE_NCM \
             HAVE_VLAN HAVE_VXLAN HAVE_GRE HAVE_ARM_CE HAVE_QCE HAVE_WATCHDOG HAVE_SSH_MLKEM \
             HAVE_SSH_SNTRUP HAVE_SOCKET_MAXCONN; do
        printf '%s=%s\n' "$v" "${!v:-?}"
    done
}

# ---------------------------------------------------------------- iptables
# Checks that the rules only use matches/targets present in the kernel.
# Usage: hd_ipt_whitelist_check FILE [KERNEL_CONFIG_FILE]
hd_ipt_whitelist_check() {
    local file="$1" kconf="${2:-}" tok sym bad=0 val
    for tok in $(grep -oE '(-m|-j) [A-Za-z0-9_]+' "$file" | awk '{print $1":"$2}' | sort -u); do
        case "$tok" in
            -j:ACCEPT|-j:DROP|-j:RETURN|-j:HD_MGMT) continue ;;
            -m:conntrack)    sym=NETFILTER_XT_MATCH_CONNTRACK ;;
            -m:tcp|-m:udp)   continue ;;   # xt_tcpudp: always with x_tables
            -m:icmp|-m:icmp6) continue ;;
            -m:addrtype)     sym=NETFILTER_XT_MATCH_ADDRTYPE ;;
            -j:REJECT)       sym=IP_NF_TARGET_REJECT ;;
            -j:DNAT|-j:SNAT) sym=NETFILTER_XT_NAT ;;
            -j:MASQUERADE)   sym=IP_NF_TARGET_MASQUERADE ;;
            -j:LOG)          sym=NETFILTER_XT_TARGET_LOG ;;
            *) echo "UNKNOWN/NOT ALLOWED: $tok"; bad=1; continue ;;
        esac
        if [ -n "$kconf" ]; then
            val=$(grep -E "^CONFIG_${sym}=" "$kconf" | cut -d= -f2)
        else
            val=$(hd_kcfg "$sym")
        fi
        case "$val" in
            y|m) ;;
            *) echo "NOT IN KERNEL: $tok ($sym)"; bad=1 ;;
        esac
    done
    return "$bad"
}

# Removes the #HD-DOT-BEGIN..#HD-DOT-END block (when DoT is not enabled).
hd_strip_dot_block() { sed '/^#HD-DOT-BEGIN/,/^#HD-DOT-END/d' "$1"; }

# ---------------------------------------------------------------- manifest / backups
# Every file change is recorded in $HD_BK/manifest:
#   SAVED <path>      - original copied to $HD_BK/files<path>
#   NEW <path>        - the file did not exist before (rollback removes it)
#   UNIT <unit> <is-enabled> <is-active>  - unit state before the change
hd_bk_init() {
    HD_BK="$HD_BACKUP_BASE/$1"
    mkdir -p "$HD_BK/files"
    chmod 700 "$HD_BACKUP_BASE" "$HD_BK"
    touch "$HD_BK/manifest"
}

hd_bk_save() {
    local p="$1"
    grep -qxF "SAVED $p" "$HD_BK/manifest" && return 0
    grep -qxF "NEW $p" "$HD_BK/manifest" && return 0
    if [ -e "$p" ] || [ -L "$p" ]; then
        mkdir -p "$HD_BK/files$(dirname "$p")"
        cp -a "$p" "$HD_BK/files$p"
        echo "SAVED $p" >> "$HD_BK/manifest"
    else
        echo "NEW $p" >> "$HD_BK/manifest"
    fi
}

# hd_install SOURCE TARGET MODE
hd_install() {
    local src="$1" dst="$2" mode="${3:-0644}"
    [ -r "$src" ] || die "missing source file $src"
    hd_bk_save "$dst"
    mkdir -p "$(dirname "$dst")"
    install -m "$mode" -o root -g root "$src" "$dst"
}

# hd_install_content TARGET MODE  (content from stdin)
hd_install_content() {
    local dst="$1" mode="${2:-0644}" tmp
    tmp=$(mktemp)
    cat > "$tmp"
    hd_install "$tmp" "$dst" "$mode"
    rm -f "$tmp"
}

hd_remove() {
    local p="$1"
    [ -e "$p" ] || [ -L "$p" ] || return 0
    hd_bk_save "$p"
    rm -f "$p"
}

hd_unit_record() {
    local u="$1" en act
    grep -q "^UNIT $u " "$HD_BK/manifest" && return 0
    en=$(systemctl is-enabled "$u" 2>/dev/null || true)
    act=$(systemctl is-active "$u" 2>/dev/null || true)
    echo "UNIT $u ${en:-unknown} ${act:-unknown}" >> "$HD_BK/manifest"
}

# Finds SSH_CONNECTION of the session that ran sudo (sudo clears the environment).
hd_find_ssh_connection() {
    local pid=$$ conn
    while [ "$pid" -gt 1 ] 2>/dev/null; do
        conn=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^SSH_CONNECTION=//p' | head -n1)
        if [ -n "$conn" ]; then echo "$conn"; return 0; fi
        pid=$(awk '/^PPid:/{print $2}' "/proc/$pid/status" 2>/dev/null || echo 1)
    done
    return 1
}

# ---------------------------------------------------------------- SBOM
# hd_sbom DIR -> sbom-cyclonedx.json + sbom-packages.tsv
hd_sbom() {
    local out="$1"
    mkdir -p "$out"
    dpkg-query -W -f '${Package}\t${Version}\t${Architecture}\t${Status}\t${Maintainer}\n' \
        | awk -F'\t' '$4 ~ /installed$/' > "$out/sbom-packages.tsv"
    python3 -I - "$out/sbom-packages.tsv" "$out/sbom-cyclonedx.json" "$(uname -r)" <<'PY'
import json, sys, uuid, datetime, platform, urllib.parse
tsv, dst, kernel = sys.argv[1], sys.argv[2], sys.argv[3]
comps = []
for line in open(tsv, encoding="utf-8", errors="replace"):
    f = line.rstrip("\n").split("\t")
    if len(f) < 3:
        continue
    name, ver, arch = f[0], f[1], f[2]
    purl = "pkg:deb/debian/%s@%s?arch=%s&distro=bookworm" % (
        urllib.parse.quote(name, safe=""), urllib.parse.quote(ver, safe=""), arch)
    comps.append({"type": "library" if name.startswith("lib") else "application",
                  "bom-ref": purl, "name": name, "version": ver, "purl": purl,
                  "supplier": {"name": f[4] if len(f) > 4 else ""}})
comps.append({"type": "operating-system", "bom-ref": "kernel", "name": "linux",
              "version": kernel, "description": "custom msm8916 kernel (boot.img), not from Debian"})
bom = {"bomFormat": "CycloneDX", "specVersion": "1.5",
       "serialNumber": "urn:uuid:" + str(uuid.uuid4()), "version": 1,
       "metadata": {"timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                    "tools": [{"vendor": "hardening-2026", "name": "hd_sbom"}],
                    "component": {"type": "device", "name": "UZ801 v3.0 (MSM8916)",
                                  "version": platform.release()}},
       "components": comps}
json.dump(bom, open(dst, "w"), indent=1)
print("SBOM: %d components -> %s" % (len(comps), dst))
PY
}
