#!/bin/bash
# msm8916-opt.sh - MSM8916 tuning (4x Cortex-A53, 381 MiB RAM) on the existing kernel.
# Usage: msm8916-opt.sh boot | iface <name> | status
# Idempotent. Every step checks whether the kernel supports it; a missing feature is
# skipped with a message, never a boot error.
#
# CPU load map (CPU0 is left for mmc0, timers and interrupts that cannot be
# moved):
#   CPU1: ci_hdrc_msm (USB gadget, usb0)
#   CPU2: wcn36xx_tx / wcn36xx_rx (Wi-Fi)
#   CPU3: bam_dma (modem BAM DMA / bam-dmux -> wwan*)
#   RPS (packet processing distribution) for usb0/wlan0/wwan*: CPU1-3 (mask e)
# The smp2p/smsm/bam-dmux interrupts are cascaded - changing affinity returns EIO (normal).
set -euo pipefail

RPS_MASK="e"
RPS_FLOW_ENTRIES=4096
RPS_FLOW_CNT=1024
TXQ_WWAN=100
TXQ_USB=100
TXQ_WLAN=200

say() { printf 'msm8916-opt: %s\n' "$*"; }

wr() { # wr FILE VALUE - a write that tolerates missing support
    local f="$1" v="$2"
    if [ -w "$f" ] && printf '%s' "$v" > "$f" 2>/dev/null; then return 0; fi
    return 1
}

irq_affinity() {
    local pattern="$1" mask="$2" irq name
    while read -r irq name; do
        if wr "/proc/irq/$irq/smp_affinity" "$mask"; then
            say "IRQ $irq ($name) -> mask $mask"
        else
            say "IRQ $irq ($name): affinity not supported (cascaded) - skipped"
        fi
    done < <(awk -v p="$pattern" -F: 'NR>1 && $0 ~ p {gsub(/ /,"",$1); n=$NF; sub(/.* /,"",n); print $1, n}' /proc/interrupts)
}

tune_iface() {
    local i="$1" d="/sys/class/net/$1" q txq
    [ -d "$d" ] || { say "$i: no interface - skipped"; return 0; }
    for q in "$d"/queues/rx-*; do
        [ -e "$q/rps_cpus" ] || continue
        wr "$q/rps_cpus" "$RPS_MASK" && say "$i $(basename "$q"): RPS=$RPS_MASK"
        wr "$q/rps_flow_cnt" "$RPS_FLOW_CNT" || true
    done
    for q in "$d"/queues/tx-*; do
        # XPS: 1 TX queue per interface - set explicitly, no effect on distribution
        [ -e "$q/xps_cpus" ] && { wr "$q/xps_cpus" "f" || true; }
    done
    case "$i" in
        wwan*) txq=$TXQ_WWAN ;;
        usb0)  txq=$TXQ_USB ;;
        wlan0) txq=$TXQ_WLAN ;;
        *)     txq="" ;;
    esac
    # Without NET_SCHED (fq_codel/CAKE) the only lever against bufferbloat is a shorter
    # pfifo_fast queue (default 1000 packets = hundreds of ms on LTE).
    if [ -n "$txq" ] && ip link set dev "$i" txqueuelen "$txq" 2>/dev/null; then
        say "$i: txqueuelen=$txq"
    fi
}

tune_qdisc_if_possible() {
    local i="$1"
    if command -v tc >/dev/null 2>&1 && tc qdisc show dev "$i" >/dev/null 2>&1; then
        if modprobe -q sch_cake 2>/dev/null; then
            tc qdisc replace dev "$i" root cake besteffort 2>/dev/null && say "$i: CAKE" && return 0
        fi
        if modprobe -q sch_fq_codel 2>/dev/null; then
            tc qdisc replace dev "$i" root fq_codel 2>/dev/null && say "$i: fq_codel" && return 0
        fi
    fi
    return 0
}

tcp_cc() {
    # tcp_bbr is loaded only by hardening-kmods.service (boot guard) - no modprobe here
    if grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control; then
        sysctl -qw net.ipv4.tcp_congestion_control=bbr && say "TCP: bbr"
    else
        say "TCP: bbr not available in the kernel (TCP_CONG_ADVANCED=n) - staying with cubic"
    fi
}

crypto_accel() {
    # No ARMv8 CE (aes/pmull/sha2) and no registered QCE: the NEON implementations are
    # the fastest. Load them so that the kernel (WireGuard-go does not use them, but
    # AF_ALG/dm-crypt do) has priority drivers.
    local m
    for m in chacha_neon poly1305_neon nhpoly1305_neon; do
        modprobe -q "$m" 2>/dev/null && say "crypto: $m"
    done
    grep -qE '^Features.* aes( |$)' /proc/cpuinfo || say "crypto: CPU without ARMv8 Crypto Extensions (NEON only)"
}

swap_setup() {
    # zram is set up by uz801-zram.service - no modprobe here.
    # /swapfile on the eMMC stays as a lower-priority reserve.
    [ -f /swapfile ] && ! grep -q '^/swapfile ' /proc/swaps && swapon /swapfile 2>/dev/null || true
    if grep -q '^/dev/zram0 ' /proc/swaps; then
        say "swap: zram0 (prio 100) + /swapfile (reserve)"
    else
        say "swap: /swapfile (zram inactive)"
    fi
}

rfs_global() {
    wr /proc/sys/net/core/rps_sock_flow_entries "$RPS_FLOW_ENTRIES" && say "RFS: rps_sock_flow_entries=$RPS_FLOW_ENTRIES"
}

status() {
    echo "--- IRQ (count per CPU0..3) ---"
    grep -E 'ci_hdrc|wcn36xx|bam_dma|mmc0' /proc/interrupts || true
    for i in /sys/class/net/*; do
        n=$(basename "$i"); [ "$n" = lo ] && continue
        printf '%-8s rps=%s txq=%s\n' "$n" "$(cat "$i/queues/rx-0/rps_cpus" 2>/dev/null || echo -)" \
            "$(cat "$i/tx_queue_len" 2>/dev/null || echo -)"
    done
    swapon --show || true
}

case "${1:-boot}" in
    boot)
        irq_affinity 'ci_hdrc' 2
        irq_affinity 'wcn36xx' 4
        irq_affinity 'bam_dma' 8
        rfs_global
        for d in /sys/class/net/*; do
            n=$(basename "$d")
            case "$n" in usb0|wlan0|wwan*) tune_iface "$n"; tune_qdisc_if_possible "$n" ;; esac
        done
        tcp_cc
        crypto_accel
        swap_setup
        ;;
    iface)
        [ -n "${2:-}" ] || { echo "usage: $0 iface <name>" >&2; exit 2; }
        # Wi-Fi/modem IRQs appear only after the firmware is loaded (after this service
        # starts), so they are also pinned when the interface comes up.
        case "$2" in
            usb0)  irq_affinity 'ci_hdrc' 2 ;;
            wlan0) irq_affinity 'wcn36xx' 4 ;;
            wwan*) irq_affinity 'bam_dma' 8 ;;
        esac
        tune_iface "$2"
        tune_qdisc_if_possible "$2"
        ;;
    status) status ;;
    *) echo "usage: $0 boot|iface <name>|status" >&2; exit 2 ;;
esac
exit 0
