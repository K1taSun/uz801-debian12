#!/bin/bash
# power-loss.sh : power cut during the first boot
. /package/build/test/common.sh
state() {
    root "$1" 90 <<'Y'
for i in {1..25}; do systemctl is-active -q regen-ssh-hostkeys || [ -s /etc/ssh/ssh_host_ed25519_key ] && break; sleep 2; done; sleep 3
swapon --show=NAME,SIZE --noheadings | tr -s ' '
[ -e /var/lib/uz801-firstboot/pending ] || echo first-boot-finished
f=$(sed -n 's/^psk=//p' /etc/NetworkManager/system-connections/hotspot.nmconnection); grep -qF "$f" /home/user/hotspot-password.txt && echo hotspot-matches
ssh-keygen -y -P '' -f /etc/ssh/ssh_host_ed25519_key; ls /etc/ssh/ssh_host_*_key | wc -l
Y
}
assess() {
    local w; w=$(state "$1")
    check "$2: swap 256M" '^/swapfile 256M' "$w"; check "$2: zram" '^/dev/zram0' "$w"
    check "$2: first boot finished" first-boot-finished "$w"; check "$2: hotspot" hotspot-matches "$w"; check "$2: SSH key" '^ssh-ed25519' "$w"
    check "$2: SSH answers" ssh-ed25519 "$(for _ in {1..12}; do host "$1" ssh-keyscan -T 5 -t ed25519 192.168.200.1 2>/dev/null | grep . && break; sleep 3; done)" # the USB network comes up shortly after "login:"
}
# state after the worst cut: incomplete swap and an empty key
start p 1; ready p
root p 30 >/dev/null <<'Y'
swapoff /swapfile; truncate -s 100M /swapfile; dd if=/dev/zero of=/swapfile bs=1M count=1 conv=notrunc status=none
date > /var/lib/uz801-firstboot/pending; : > /etc/ssh/ssh_host_ed25519_key; sync
Y
power_cut p; start p 1; ready p; assess p "empty key and incomplete swap"; power_cut p
cut_at() {
    local s=$1 n _; n=c${s%.*}; start "$n" "$((20 + ${s%.*}))"
    for _ in {1..900}; do grep -q "uz801-firstboot" "$n.log" && break; sleep 0.1; done
    sleep "$s"; power_cut "$n"; start "$n" "$((20 + ${s%.*}))"; ready "$n"; assess "$n" "power cut after $s s"; power_cut "$n"
}
cut_at 0.3 & cut_at 2.5 & cut_at 12 &
wait
