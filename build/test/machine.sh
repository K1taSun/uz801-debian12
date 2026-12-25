#!/bin/bash
set -e
# machine.sh IMAGE : disk /w/vm/base.raw with the image + test additions (Debian kernel, virtual USB and Wi-Fi)
B=base; Z=${1:?}; cd /w/vm; V=$(ls k/lib/modules); K=k/lib/modules/$V
depmod -b k $V 2>/dev/null || { apt-get install -y -qq kmod xz-utils >/dev/null 2>&1; depmod -b k $V; }
mkdir -p b; dpkg -x busybox-static*.deb b
rm -rf i; mkdir -p i/{bin,m,proc,sys,dev,root}; cp "$(find b/bin b/usr/bin -name busybox -type f 2>/dev/null | head -1)" i/bin/busybox
: > i/m/list
for m in virtio_pci virtio_blk ext4 zram; do modprobe -d $PWD/k -S $V --show-depends $m | awk '$1=="insmod"{print $2}'; done | awk '!s[$0]++' | while read f; do b=$(basename $f .xz); case $f in *.xz) xz -dc $f > i/m/$b;; *) cp $f i/m/$b;; esac; echo $b >> i/m/list; done
cat > i/init <<'X'
#!/bin/busybox sh
B=/bin/busybox
$B mount -t proc p /proc; $B mount -t sysfs s /sys; $B mount -t devtmpfs d /dev
for m in $($B cat /m/list); do $B insmod /m/$m; done
i=0; while [ ! -b /dev/vda1 ] && [ $i -lt 50 ]; do $B sleep 0.2; i=$((i+1)); done
$B mount -t ext4 -o rw /dev/vda1 /root || exec $B sh
$B mount --move /dev /root/dev; $B umount /proc /sys
exec $B switch_root /root /sbin/init
X
chmod +x i/init; (cd i && find . | cpio -o -H newc --quiet | gzip -1) > initrd.gz
# disk: GPT with a 3900 MiB "rootfs" partition > 3406 MiB image
python3 /package/sources/image/ext4-sparse.py expand "$Z" /w/vm/fs.raw 00
rm -f $B.raw; truncate -s 3904M $B.raw
printf 'label: gpt\nstart=2048, size=7987200, name=rootfs\n' | sfdisk -q $B.raw
dd if=fs.raw of=$B.raw bs=1M seek=1 conv=notrunc,sparse status=none; rm fs.raw
# test-only additions: modules of the test kernel, the usb0 interface name, virtual Wi-Fi
L=$(losetup -f --show -o 1048576 $B.raw); mkdir -p mnt; mount $L mnt;
cp -a $K mnt/usr/lib/modules/; cp k/boot/config-$V mnt/boot/; depmod -b mnt $V
mkdir -p mnt/etc/systemd/network
# the "computer" side of the virtual USB is bridged with the VM network card -> tap in the container
printf '[Match]\nDriver=rndis_host cdc_ether\n[Link]\nName=hostusb\n' > mnt/etc/systemd/network/10-test.link
printf '[keyfile]\nunmanaged-devices=interface-name:eth0;interface-name:hostusb;interface-name:br-test\n' > mnt/etc/NetworkManager/conf.d/99-test.conf
echo "options mac80211_hwsim radios=1" > mnt/etc/modprobe.d/test.conf
printf 'mac80211_hwsim\nrndis_host\nlibcomposite\nusb_f_rndis\ndummy_hcd\n' > mnt/etc/modules-load.d/test.conf
cat > mnt/etc/systemd/system/test-bridge.service <<'X'
[Unit]
DefaultDependencies=no
After=local-fs.target
[Service]
ExecStart=/bin/bash -c 'ip link add br-test type bridge; ip link set br-test up; while :; do for i in eth0 hostusb; do [ -e /sys/class/net/$i ] && [ ! -e /sys/class/net/$i/master ] && ip link set $i master br-test up; done; sleep 1; done'
[Install]
WantedBy=sysinit.target
X
ln -s ../test-bridge.service mnt/etc/systemd/system/sysinit.target.wants/test-bridge.service
printf '[Unit]\nDefaultDependencies=no\nAfter=local-fs.target\n[Service]\nEnvironment=HOME=/root TERM=dumb\nExecStart=/bin/bash\nStandardInput=tty-force\nStandardOutput=tty\nTTYPath=/dev/hvc0\nRestart=always\n' > mnt/etc/systemd/system/test-root.service
ln -s ../test-root.service mnt/etc/systemd/system/sysinit.target.wants/test-root.service
ln -s /dev/null mnt/etc/systemd/system/serial-getty@hvc0.service
umount mnt; losetup -d $L; cp k/boot/vmlinuz-$V vmlinuz; ls -las $B.raw initrd.gz vmlinuz; cat i/m/list | tr '\n' ' '
