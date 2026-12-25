#!/bin/bash
# kmods-load.sh - hardening-2026 stage 3 (installed to /usr/local/lib/hardening-2026/).
# Loads the modules built for the RUNNING kernel, enables BBR
# and extra firewall rules. Called by hardening-kmods.service.
#
#   kmods-load.sh start   - boot guard + loading
#   kmods-load.sh stop    - remove the rules, rmmod (in reverse order)
#   kmods-load.sh status
#
# Boot guard: kmods.trying is created before loading and removed after 180 s of stable running.
# If kmods.trying survives 3 boots in a row, the system crashes after loading (panic ->
# kernel.panic=10 -> reboot) - the modules are disabled and nothing is loaded.
set -euo pipefail
S=/var/lib/hardening-2026
TAG="hardening-kmods"
MODS_ORDER="tcp_bbr x_tables xt_TCPMSS xt_limit xt_hashlimit nf_conncount xt_connlimit xt_recent"
OWN="tcp_bbr xt_recent xt_connlimit nf_conncount xt_hashlimit xt_limit xt_TCPMSS"

say() { echo "$TAG: $*"; logger -t "$TAG" -- "$*" 2>/dev/null || true; }

ipt_add() { # ipt_add TABLE CHAIN POSITION rule... (idempotent)
    local t="$1" c="$2" p="$3"; shift 3
    iptables-legacy -t "$t" -C "$c" "$@" 2>/dev/null || iptables-legacy -t "$t" -I "$c" "$p" "$@"
}
ipt_del() {
    local t="$1" c="$2"; shift 2
    while iptables-legacy -t "$t" -C "$c" "$@" 2>/dev/null; do iptables-legacy -t "$t" -D "$c" "$@"; done
}

FW_RULES() { # $1 = ipt_add|ipt_del ; one list of rules for adding and removing
    local f="$1"
    # MSS clamping for LTE traffic (avoids stalls when the carrier's MTU is < 1500)
    if [ "$f" = ipt_add ]; then
        ipt_add mangle FORWARD 1 -o wwan+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
        ipt_add mangle FORWARD 1 -i wwan+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
        # SSH protection: >30 new connections/min from one address -> DROP (no SYN cookies in the kernel;
        # together with MaxConnections the limit protects against flooding)
        ipt_add filter HD_MGMT 1 -p tcp --dport 22 -m conntrack --ctstate NEW -m hashlimit \
            --hashlimit-above 30/min --hashlimit-burst 30 --hashlimit-mode srcip --hashlimit-name hd_ssh -j DROP
        # Hotspot: limit on new connections to the router and max 32 simultaneous ones per client
        ipt_add filter INPUT 4 -i wlan0 -m conntrack --ctstate NEW -m hashlimit \
            --hashlimit-above 30/sec --hashlimit-burst 60 --hashlimit-mode srcip --hashlimit-name hd_wlan -j DROP
        ipt_add filter INPUT 4 -i wlan0 -p tcp --syn -m connlimit --connlimit-above 32 --connlimit-mask 32 -j DROP
        # Rate-limited log of dropped packets (the in-RAM journal is not flooded)
        iptables-legacy -C INPUT -m limit --limit 6/min --limit-burst 10 -j LOG --log-prefix "hd-drop: " --log-level 6 2>/dev/null \
            || iptables-legacy -A INPUT -m limit --limit 6/min --limit-burst 10 -j LOG --log-prefix "hd-drop: " --log-level 6
    else
        ipt_del mangle FORWARD -o wwan+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
        ipt_del mangle FORWARD -i wwan+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
        ipt_del filter HD_MGMT -p tcp --dport 22 -m conntrack --ctstate NEW -m hashlimit \
            --hashlimit-above 30/min --hashlimit-burst 30 --hashlimit-mode srcip --hashlimit-name hd_ssh -j DROP
        ipt_del filter INPUT -i wlan0 -m conntrack --ctstate NEW -m hashlimit \
            --hashlimit-above 30/sec --hashlimit-burst 60 --hashlimit-mode srcip --hashlimit-name hd_wlan -j DROP
        ipt_del filter INPUT -i wlan0 -p tcp --syn -m connlimit --connlimit-above 32 --connlimit-mask 32 -j DROP
        ipt_del filter INPUT -m limit --limit 6/min --limit-burst 10 -j LOG --log-prefix "hd-drop: " --log-level 6
    fi
}

start() {
    mkdir -p "$S"
    [ -e "$S/kmods.enabled" ] || { say "disabled (no $S/kmods.enabled)"; return 0; }
    # kmods.trying from THIS boot (e.g. a manual service restart) does not mean a crash
    if [ -e "$S/kmods.trying" ] && [ "$(cat "$S/kmods.trying")" != "$(cat /proc/sys/kernel/random/boot_id)" ]; then
        # one power cut is not a crash: disable only after 3 failed boots in a row
        local n
        n=$(( $(cat "$S/kmods.count" 2>/dev/null || echo 0) + 1 ))
        echo "$n" > "$S/kmods.count"
    fi
    if [ "$(cat "$S/kmods.count" 2>/dev/null || echo 0)" -ge 3 ]; then
        rm -f "$S/kmods.enabled" "$S/kmods.count"
        [ ! -e "$S/kmods.trying" ] || mv "$S/kmods.trying" "$S/kmods.disabled-$(date +%Y%m%d-%H%M%S)"
        sync
        say "THREE BOOTS IN A ROW DID NOT LAST 180 s AFTER LOADING THE MODULES - modules disabled"
        return 0
    fi
    cat /proc/sys/kernel/random/boot_id > "$S/kmods.trying"
    sync
    local m
    # 6.7: modules from updates/hardening-2026; 6.12-uz801: the same features built in or
    # shipped as signed kernel modules. A missing module is an error only if it is not built in.
    local builtin
    builtin="/lib/modules/$(uname -r)/modules.builtin"
    for m in $MODS_ORDER; do
        modprobe "$m" 2>/dev/null || grep -qE "/${m//-/[-_]}\.ko$" "$builtin" \
            || { say "module $m is missing (and not built in)"; return 1; }
    done
    # zram and swappiness: separate service uz801-zram.service
    sysctl -qw net.ipv4.tcp_congestion_control=bbr
    FW_RULES ipt_add
    systemctl stop hardening-kmods-stable.timer >/dev/null 2>&1 || true
    systemctl reset-failed hardening-kmods-stable.timer hardening-kmods-stable.service >/dev/null 2>&1 || true
    systemd-run --quiet --unit=hardening-kmods-stable --on-active=180 \
        /bin/rm -f "$S/kmods.trying" "$S/kmods.count" >/dev/null 2>&1 || rm -f "$S/kmods.trying" "$S/kmods.count"
    say "loaded: tcp=$(sysctl -n net.ipv4.tcp_congestion_control), xt rules OK"
}

stop() {
    FW_RULES ipt_del || true
    sysctl -qw net.ipv4.tcp_congestion_control=cubic || true
    local m
    for m in $OWN; do
        if [ -d "/sys/module/$m" ]; then rmmod "$m" 2>/dev/null || say "cannot remove $m (in use)"; fi
    done
    # A clean stop (e.g. at shutdown) proves that there was no panic.
    rm -f "$S/kmods.trying" "$S/kmods.count"
    say "stopped"
}

status() {
    local m
    for m in $OWN; do printf '%-14s %s\n' "$m" "$([ -d "/sys/module/$m" ] && echo loaded || echo -)"; done
    cat /proc/swaps
    [ -r /sys/block/zram0/mm_stat ] && echo "zram mm_stat: $(cat /sys/block/zram0/mm_stat)"
    echo "tcp: $(sysctl -n net.ipv4.tcp_congestion_control)"
    local f; for f in "$S"/kmods*; do [ -e "$f" ] && echo "marker: $(basename "$f")"; done; true
}

case "${1:-}" in
    start) start ;;
    stop) stop ;;
    status) status ;;
    *) echo "usage: $0 start|stop|status" >&2; exit 2 ;;
esac
