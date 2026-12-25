#!/bin/bash
set -euo pipefail
apt-get update -qq >/dev/null; apt-get install -y -qq --no-install-recommends gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu make bc flex bison libssl-dev libelf-dev kmod xz-utils python3 >/dev/null
cd /w/linux
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
R=$(make -s kernelrelease)
rm -rf /w/stage && mkdir -p /w/stage/boot
make -s INSTALL_MOD_PATH=/w/stage INSTALL_MOD_STRIP=1 modules_install
rm -f /w/stage/lib/modules/$R/build /w/stage/lib/modules/$R/source
cp arch/arm64/boot/Image.gz /w/stage/boot/Image.gz-$R
cp arch/arm64/boot/dts/qcom/msm8916-yiming-uz801v3.dtb /w/stage/boot/msm8916-yiming-uz801v3.dtb-$R
cp System.map /w/stage/boot/System.map-$R
cp .config /w/stage/boot/config-$R
cp arch/arm64/boot/Image /w/stage/boot/vmlinuz-$R
# signatures: an unsigned module does not load with MODULE_SIG_FORCE
n=0; bad=0; for f in $(find /w/stage/lib/modules -name '*.ko'); do n=$((n+1)); tail -c 28 "$f" | grep -q "Module signature appended" || { bad=$((bad+1)); echo "UNSIGNED: $f"; }; done
echo "modules: $n, unsigned: $bad"
# Debian 12 has a merged /usr: /lib -> usr/lib. The archive must NOT contain directory entries
# (a "lib/" entry once replaced the /lib symlink with a real directory and broke the system).
# Modules go under usr/lib/modules and only files go into the archive.
mkdir -p /w/stage/usr/lib
mv /w/stage/lib/modules /w/stage/usr/lib/modules
rmdir /w/stage/lib
cd /w/stage
find usr boot -type f | LC_ALL=C sort > /w/stage.files
tar -czf /k/kernel-$R.tar.gz --no-recursion -T /w/stage.files
# gate: no directories, no symlinks, no paths outside usr/lib/modules/$R and boot/
if tar -tvzf /k/kernel-$R.tar.gz | grep -v '^-'; then echo "ERROR: the archive contains entries other than files" >&2; exit 1; fi
if tar -tzf /k/kernel-$R.tar.gz | grep -vE "^(usr/lib/modules/$R/|boot/[^/]+-$R$)"; then echo "ERROR: unexpected path in the archive" >&2; exit 1; fi
ls -l /k/kernel-$R.tar.gz && echo "$R" > /k/release.txt
du -sh /w/stage/usr/lib/modules/$R
