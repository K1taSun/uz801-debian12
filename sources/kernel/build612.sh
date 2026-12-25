#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq >/dev/null
apt-get install -y -qq --no-install-recommends gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu make bc flex bison \
  libssl-dev libelf-dev python3 cpio kmod xz-utils gcc libc6-dev ca-certificates device-tree-compiler openssl rsync >/dev/null
cd /w/linux
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=uz801
cp /k/out-final.config .config # config of the published kernel; the options added to the stock one are in uz801-router.fragment
make olddefconfig >/dev/null
echo "release: $(make -s kernelrelease)"
make -j"$(nproc)" Image.gz modules dtbs 2>&1 | grep -E "error|Error" | head -20 || true
ls -l arch/arm64/boot/Image.gz arch/arm64/boot/dts/qcom/msm8916-yiming-uz801v3.dtb
