#!/bin/bash
# Tests of the finished image in an ARM64 machine (QEMU). Output: [OK] / [FAIL] lines. Does not touch the modem.
# In the package folder, on a computer with Docker (about 5 GB RAM, 12 cores, 5 GB disk):
#   docker run --rm --privileged -v "$PWD:/package:ro" -v uz801-test:/w debian:bookworm bash /package/build/test/run.sh
# The machine uses the Debian kernel; only kernel.sh starts the stick's own one. LTE and real Wi-Fi are not covered.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
rm -f /run/netns/* # restarting the same container leaves dead networks behind
D=/package/build/test; mkdir -p /w/vm /w/results; cd /w
echo "deb http://deb.debian.org/debian bookworm-backports main" > /etc/apt/sources.list.d/bp.list
dpkg --add-architecture arm64; apt-get update -qq
apt-get install -y -qq --no-install-recommends qemu-system-arm qemu-system-data qemu-utils iproute2 iptables fdisk e2fsprogs cpio kmod xz-utils expect openssh-client iputils-ping python3 procps ca-certificates >/dev/null 2>&1
ip netns add zero # the first "netns add" mounts /run/netns; in parallel it can fail
sysctl -qw net.ipv4.ip_forward=1; iptables -t nat -A POSTROUTING -s 10.77.0.0/16 -o eth0 -j MASQUERADE
gzip -dc /package/images/rootfs.img.gz > rootfs.img; sha256sum -c /package/images/rootfs.img.sha256
rm -rf vm; mkdir vm; cd vm
j=$(apt-cache madison linux-image-arm64:arm64 | awk '/backports/{print $3; exit}')
j=$(apt-cache show "linux-image-arm64:arm64=$j" | awk '/^Depends:/{print $2; exit}')
apt-get download -qq "$j:arm64" busybox-static:arm64 2>/dev/null; mkdir k; dpkg -x linux-image*.deb k
bash $D/machine.sh /w/rootfs.img >/dev/null; rm -f /w/rootfs.img /w/results/*
echo "machine ready, tests are running"
r() { local n=$1; shift; bash "$D/$1.sh" "${@:2}" > "/w/results/$n.txt" 2>&1; }
# two machines at once: more of them make every command so slow that time limits decide the results
(r network network; r accounts accounts; r firmware firmware) &
(r 1 bundle 1 network; r 2 bundle 2 development; r 3 bundle 3 tools) &
wait
r power-loss power-loss; r kernel kernel
cat /w/results/*.txt
echo "RESULT: $(cat /w/results/*.txt | grep -c '^\[OK\]') OK, $(cat /w/results/*.txt | grep -c '^\[FAIL\]') FAIL"
! grep -q '^\[FAIL\]' /w/results/*.txt
