#!/bin/bash
# firmware.sh : firmware from the boot partition at the first boot, and the whole install.sh with a fake fastboot.
# Random files with the same names stand in for the real firmware.
. /package/build/test/common.sh
mkdir -p fw/wlan/prima
for f in mba.mbn modem.mdt modem.b{00..25} wcnss.mdt wcnss.b0{0..6} wlan/prima/WCNSS_qcom_wlan_nv.bin; do head -c 800000 /dev/urandom > "fw/$f"; done
tar -C fw -czf fw.tgz mba.mbn $(cd fw && ls -d modem.* wcnss.*) wlan/prima/WCNSS_qcom_wlan_nv.bin
EXPECTED=$(cd fw && find . -type f | LC_ALL=C sort | xargs sha256sum | sha256sum)
image() { # image OUTPUT : as in the installer
    truncate -s 16M "$1"; printf 'UZ801-FIRMWARE-1 %s %s ' "$(stat -c %s fw.tgz)" "$(sha256sum fw.tgz | cut -d' ' -f1)" >> "$1"
    truncate -s $((16777216 + 512)) "$1"; cat fw.tgz >> "$1"
}
state() {
    root "$1" 90 <<'Y'
for i in {1..30}; do [ -e /var/lib/uz801-firstboot/pending ] || break; sleep 2; done
[ -e /var/lib/uz801-firstboot/pending ] || echo finished
cd /usr/lib/firmware; echo "sum $(find . -type f ! -name 'regulatory*' | LC_ALL=C sort | xargs -r sha256sum | sha256sum)"
echo "modes $(find . -type f ! -perm 644 ! -name 'regulatory*' | wc -l)$(find . -type d ! -perm 755 | wc -l)"
echo "leftovers $(ls -d /var/tmp/uz801-fw.* 2>/dev/null | wc -l)"; echo "runs $(grep -c '== done' /var/log/uz801-firstboot.log)"
grep -hE "firmware|partition" /var/log/uz801-firstboot.log
# not su: it refuses until the start password is changed
setpriv --reuid=1000 --regid=1000 --clear-groups tar -C /lib/firmware -chf - mba.mbn $(cd /lib/firmware; ls -d modem.* wcnss.*) wlan >/dev/null && echo user-reads
Y
}
ssh_ok() { local _; for _ in {1..12}; do host "$1" ssh-keyscan -T 5 -t ed25519 192.168.200.1 2>/dev/null | grep . && break; sleep 3; done; }
good() { # good VM DESCRIPTION
    for _ in {1..150}; do [ "$(grep -c 'login:' "$1.log")" -ge 1 ] && break; sleep 2; done; sleep 5
    local w; w=$(state "$1")
    check "$2: files identical" "^sum $EXPECTED" "$w"; check "$2: modes" '^modes 00$' "$w"; check "$2: the user can copy them" user-reads "$w"
    check "$2: first boot finished once" '^runs 1$' "$w"; check "$2: SSH answers" ssh-ed25519 "$(ssh_ok "$1")"
}
broken() { # broken VM DESCRIPTION PATTERN
    ready "$1"; local w; w=$(state "$1"); check "$2: message" "$3" "$w"; check "$2: boot finished" '^finished' "$w"; check "$2: SSH answers" ssh-ed25519 "$(ssh_ok "$1")"; power_cut "$1"
}
image ok.img; cp ok.img damaged.img; printf 'xxxx' | dd of=damaged.img bs=1 seek=20000000 conv=notrunc status=none
rm -f kf kf.pub; K=$(ssh-keygen -q -t ed25519 -N '' -f kf && cut -d' ' -f1,2 kf.pub | tr ' ' ,)
boot f1 ok.img; boot f2 damaged.img; boot f3 ok.img 512
a() { start f1 61 "uz801.key=$K"; good f1 "firmware from boot"; check "firmware from boot: the system rebooted" '^2$' "$(grep -c 'Linux version' f1.log)"; }
b() { start f2 62; broken f2 "damaged firmware" damaged; start f4 64; broken f4 "no firmware" 'no boot partition|no firmware'; }
c() { # power cut while unpacking; boot shifted by 512 KiB as with lk2nd
    start f3 63; for _ in {1..900}; do grep -q "Starting.*uz801-firstboot" f3.log && break; sleep 0.1; done; sleep 5; power_cut f3
    start f3 63; good f3 "power cut during firmware"; power_cut f3
}
a & b & c & wait
# the whole install.sh: copies the firmware from a running machine, "fastboot" only puts the files aside
root f1 30 >/dev/null <<<'chage -d "$(date +%F)" user'
cp -r /package /w/copy; rm -rf /w/copy/firmware /w/copy/work
cat > fastboot <<'Y'
#!/bin/bash
case "$*" in devices) printf 'TEST\tfastboot\n' ;; *size:rootfs) echo "partition-size:rootfs: 0xd4dfbe00" >&2 ;; *size:boot) echo "partition-size:boot: 0x4000000" >&2 ;;
"flash boot "*) cp "$3" /w/vm/written.img ;; *flash*rootfs*) sha256sum "${@: -1}" > /w/vm/written.sha ;; esac
Y
chmod +x fastboot; mkdir -p ~/.ssh; printf 'Host *\n StrictHostKeyChecking no\n UserKnownHostsFile /dev/null\n' > ~/.ssh/config
w=$(host f1 env FASTBOOT=/w/vm/fastboot YES=1 KEY=/w/vm/kf.pub bash /w/copy/install.sh 2>&1 </dev/null)
check "install.sh: complete run" 'DONE - the modem works' "$w"; check "install.sh: correct image" "^$(cut -c1-64 /package/images/rootfs.img.sha256)" "$(cat written.sha)"
power_cut f1; rm -f f1.qcow; boot f1 written.img; start f1 61; good f1 "firmware from install.sh"; power_cut f1
# modem without a system and without a copy: the installer must not write anything
rm -rf /w/copy/firmware written.img
w=$(host f1 env FASTBOOT=/w/vm/fastboot YES=1 KEY=/w/vm/kf.pub bash /w/copy/install.sh 2>&1 </dev/null)
check "install.sh: refuses without firmware" 'no firmware' "$w"; [ ! -e written.img ] && echo "[OK]   install.sh: nothing written" || echo "[FAIL] install.sh: wrote although there is no firmware"
rm -rf /w/copy
