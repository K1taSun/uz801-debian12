#!/bin/bash
# Default password of the UZ801 image: 1234567890, expired from the start
# (PAM forces a change at the first login, also when logging in with a key).
#   password-login.sh ROOTFS_DIR SHA512_HASH
# SHA512_HASH: output of "openssl passwd -6 1234567890".
set -euo pipefail
R=${1:?rootfs directory}
HASH=${2:?password hash}
[[ "$HASH" == '$6$'* ]] || { echo "expected a SHA-512 hash (\$6\$...)" >&2; exit 1; }
[ -L "$R/lib" ] && [ -f "$R/etc/debian_version" ] || { echo "$R is not a Debian rootfs" >&2; exit 1; }
cd "$R"
# field 3 (last change) = 0 means expired
awk -F: -v OFS=: -v h="$HASH" '$1=="user"{$2=h; $3=0} {print}' etc/shadow > etc/shadow.new
chmod 640 etc/shadow.new
chown 0:42 etc/shadow.new
mv -f etc/shadow.new etc/shadow
cp -a etc/shadow etc/shadow-
echo "user has the default password, change forced at the first login"
