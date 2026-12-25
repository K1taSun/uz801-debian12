#!/bin/bash
# kernel.sh : the stick's own kernel (from images/boot-*.img) with the real ip, tc and iptables of the image.
# The other tests use the Debian kernel, so only this one shows whether our kernel honours the file capabilities.
# There is no console in QEMU for this kernel: the machine powers off only when every condition is met, otherwise it hangs.
. /package/build/test/common.sh
rm -rf kt; mkdir -p kt/mnt kt/r/{usr/bin,usr/sbin,run,proc,dev}; L=$(losetup -f --show -o 1048576 base.raw); mount -o ro "$L" kt/mnt || { echo "[FAIL] cannot mount the test disk"; losetup -d "$L"; exit 1; }
cp -a kt/mnt/usr/bin/{ip,setpriv,env} kt/r/usr/bin/; cp -a kt/mnt/usr/sbin/{tc,iw,xtables-legacy-multi,iptables-legacy} kt/r/usr/sbin/
mkdir -p kt/r/usr/lib/aarch64-linux-gnu/xtables; cp -a kt/mnt/usr/lib/aarch64-linux-gnu/xtables/libxt_standard.so kt/r/usr/lib/aarch64-linux-gnu/xtables/; cp -L kt/mnt/usr/lib/ld-linux-aarch64.so.1 kt/r/usr/lib/
cp -a kt/mnt/usr/lib/aarch64-linux-gnu/tc kt/r/usr/lib/aarch64-linux-gnu/ # delay distributions for netem
libs() { # libs FILE : its libraries, recursively; few files, because copying them in QEMU is slow
    local l; for l in $(grep -aoE 'lib[A-Za-z0-9_+-]+\.so[.0-9]*' "$1" | sort -u); do
        [ -e "kt/mnt/usr/lib/aarch64-linux-gnu/$l" ] && [ ! -e "kt/r/usr/lib/aarch64-linux-gnu/$l" ] || continue
        cp -L "kt/mnt/usr/lib/aarch64-linux-gnu/$l" kt/r/usr/lib/aarch64-linux-gnu/; libs "kt/r/usr/lib/aarch64-linux-gnu/$l"
    done
}
for f in kt/r/usr/bin/* kt/r/usr/sbin/*; do libs "$f"; done
for d in bin sbin lib; do ln -s "usr/$d" "kt/r/$d"; done; chmod 1777 kt/r/run
mke2fs -q -t ext4 -b 4096 -d kt/r kt/fs.img 32M
prepare() { # prepare BOOT_IMAGE : kt/Image and kt/i.gz
    local V f; V=$(basename "$1" .img); V=${V#boot-}
    python3 -c "import runpy,sys; m=runpy.run_path('/package/sources/kernel/make-bootimg.py',run_name='m'); open('kt/kernel.gz','wb').write(m['parse'](sys.argv[1])['kernel'])" "$1"
    python3 -c "import zlib; d=open('kt/kernel.gz','rb').read(); open('kt/Image','wb').write(zlib.decompressobj(31).decompress(d))"
    rm -rf kt/i; mkdir -p kt/i/{bin,m,proc,sys,dev,r}; cp i/bin/busybox kt/i/bin/; cp kt/fs.img kt/i/
    modprobe -d "$PWD/kt/mnt" -S "$V" --show-depends iptable_filter | awk '$1=="insmod"{print $2}' | while read -r f; do cp "$f" kt/i/m/; basename "$f" >> kt/i/list; done
    mkdir -p kt/i/{sbin,"lib/modules/$V/kernel/drivers"}; ln -s /bin/busybox kt/i/sbin/modprobe # the kernel loads modules through it
    cp -a kt/mnt/usr/lib/modules/"$V"/kernel/{net,crypto,lib} "kt/i/lib/modules/$V/kernel/"; cp -a "kt/mnt/usr/lib/modules/$V/kernel/drivers/net" "kt/i/lib/modules/$V/kernel/drivers/"
    cp kt/mnt/usr/lib/modules/"$V"/modules.{dep,alias,symbols} "kt/i/lib/modules/$V/"
    mkdir kt/i/lib/firmware; for f in regulatory.db regulatory.db.p7s; do cp "kt/mnt/usr$(readlink kt/mnt/etc/alternatives/$f)" kt/i/lib/firmware/$f; done
    cat > kt/i/init <<'X'
#!/bin/busybox sh
B=/bin/busybox; hang() { while :; do $B sleep 9; done; }
$B mount -t proc p /proc; $B mount -t sysfs s /sys; $B mount -t devtmpfs d /dev
for m in $($B cat /list); do $B insmod /m/$m || hang; done
echo 64M > /sys/block/zram0/disksize; $B dd if=/fs.img of=/dev/zram0 bs=1M; $B mount -t ext4 /dev/zram0 /r || hang
$B mount -t proc p /r/proc
C=+net_admin,+net_raw,+net_bind_service
u() { $B chroot /r /usr/bin/setpriv --reuid=1000 --regid=1000 --clear-groups --inh-caps=$1 "$2" $3; }
$B grep -q mode=root /proc/cmdline && u() { [ "$1" = -all ] || $B chroot /r /usr/bin/env PATH=/usr/sbin:/usr/bin "$2" $3; } # everything but the capabilities
for t in "ip:link set lo up" "tc:qdisc replace dev lo root pfifo" "iptables-legacy:-A OUTPUT -d 203.0.113.1 -j ACCEPT"; do
    u $C ${t%%:*} "${t#*:}" || hang          # session of the netdev group
    $B grep -q mode=root /proc/cmdline || ! u -all ${t%%:*} "${t#*:}" || hang # any other account
done
$B grep -q mode=lab /proc/cmdline || $B poweroff -f
$B modprobe ipv6 # loaded at boot on the stick
K=0x0102030405060708090a0b0c0d0e0f1011121314; K32=0x000102030405060708090a0b0c0d0e0f000102030405060708090a0b0c0d0e0f; x="xfrm state add src 127.0.0.1 dst 127.0.0"
for t in "tc:qdisc replace dev lo root netem delay 5ms 1ms distribution normal loss 1%" "tc:qdisc replace dev lo root tbf rate 1mbit burst 32kbit latency 400ms" \
    "tc:qdisc replace dev lo root handle 1: htb default 10" "tc:class add dev lo parent 1: classid 1:10 htb rate 1mbit" "ip:link add gtp0 type gtp role sgsn" \
    "ip:link add t1 type gre remote 127.0.0.2 local 127.0.0.1" "ip:link add t2 type ipip remote 127.0.0.2 local 127.0.0.1" "ip:link add t3 type dummy" \
    "ip:link add t4 type bond" "ip:link add t5 type vrf table 10" \
    "ip:$x.2 proto esp spi 0x1 mode tunnel aead rfc4106(gcm(aes)) $K 128" "ip:$x.3 proto esp spi 0x2 mode tunnel enc cbc(aes) $K32 auth-trunc hmac(sha256) $K32 128" \
    "ip:-6 xfrm state add src ::1 dst ::2 proto esp spi 0x3 mode tunnel aead rfc4106(gcm(aes)) $K 128"; do
    ! u -all ${t%%:*} "${t#*:}" && u $C ${t%%:*} "${t#*:}" || hang
done
$B modprobe sctp && [ -d /proc/net/sctp ] && $B modprobe nf_conntrack_netlink || hang
u $C iw "reg reload" && u $C iw "reg set PL" && $B sleep 2 && u $C iw "reg get" | $B grep -q "country PL" || hang # the kernel accepts the signature of the database
$B modprobe qcom_bam_dmux && [ -d /sys/bus/platform/drivers/bam-dmux ] || hang # LTE data driver, built with our patch
$B poweroff -f
X
    chmod +x kt/i/init; (cd kt/i && find . | cpio -o -H newc --quiet | gzip -1) > kt/i.gz
}
boot_ok() { # boot_ok MODE : 0 = every condition met
    timeout 60 qemu-system-aarch64 -M virt,gic-version=2 -cpu cortex-a53 -smp 2 -m 1024 -display none -serial none -monitor none -nic none -no-reboot \
        -kernel kt/Image -initrd kt/i.gz -append "panic=0 mode=$1" 2>/dev/null
}
verdict() { # verdict BOOT_IMAGE : works, no-capabilities or broken-test
    prepare "$1"; boot_ok netdev & local p=$!
    if ! boot_ok root; then echo broken-test; wait $p; elif wait $p; then echo works; else echo no-capabilities; fi
}
N=$(ls /package/images/boot-*.img)
check "$(basename "$N"): ip, tc and iptables work only for netdev" '^works$' "$(verdict "$N")"
if boot_ok lab; then w=works; else w=refused; fi
check "labs: netem, tbf, htb, GTP, IPsec, GRE, IPIP, dummy, bond and VRF work only for netdev; SCTP, the conntrack list, the LTE data driver and the Wi-Fi country work" '^works$' "$w"
# the previous kernel was built without CONFIG_EXT4_FS_SECURITY: proof that the test notices it
check "control: the previous kernel is recognized as lacking file capabilities" '^no-capabilities$' "$(verdict /package/images/rescue/boot-6.12.121-uz801.img)"
umount kt/mnt; losetup -d "$L"; rm -rf kt
