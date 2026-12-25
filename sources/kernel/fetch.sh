#!/bin/bash
# Source: msm8916-mainline v6.12.1-msm8916 raised to 6.12.123 (longterm, kernel.org) plus the two bam-dmux patches
# /k is this folder with https://github.com/msm8916-mainline/linux/archive/refs/tags/v6.12.1-msm8916.tar.gz saved as linux-6.12.1-msm8916.tar.gz
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq >/dev/null
apt-get install -y -qq --no-install-recommends curl ca-certificates xz-utils patch >/dev/null
cd /w
rm -rf linux && mkdir linux
tar -xzf /k/linux-6.12.1-msm8916.tar.gz -C linux --strip-components=1
curl -sSLO https://cdn.kernel.org/pub/linux/kernel/v6.x/patch-6.12.1.xz
curl -sSLO https://cdn.kernel.org/pub/linux/kernel/v6.x/patch-6.12.123.xz
curl -sSL https://cdn.kernel.org/pub/linux/kernel/v6.x/sha256sums.asc | grep -E " patch-6\.12\.(1|123)\.xz$" > sums
sha256sum -c sums
cd linux
grep -E "^(VERSION|PATCHLEVEL|SUBLEVEL)" Makefile | tr '\n' ' '; echo
xzcat ../patch-6.12.1.xz | patch -p1 -R -s
# one hunk for drivers/leds/flash/leds-ktd2692.c is rejected: this tree has its own version of that driver, unused on the stick
xzcat ../patch-6.12.123.xz | patch -p1 -s -f || [ "$(find . -name '*.rej')" = ./drivers/leds/flash/leds-ktd2692.c.rej ]
patch -p1 < /k/bam-dmux-stats.patch
patch -p1 < /k/bam-dmux-recover.patch
