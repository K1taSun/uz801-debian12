#!/bin/bash
# Packs a finished rootfs: ext4 -> sparse image (used blocks only) -> one gzip file.
#   pack-image.sh ROOTFS WORK_DIR ext4-sparse.py IMAGES_DIR
# A new file system, so it contains no deleted files and no old journal.
set -euo pipefail
R=${1:?} W=${2:?} SP=${3:?} OUT=${4:?}
SIZE=3571429376 # as in the previous release; the first boot grows it to a larger partition
M=$(mktemp -d)
trap 'umount "$M" 2>/dev/null || true; rmdir "$M"' EXIT
rm -f "$W/new.raw"; truncate -s "$SIZE" "$W/new.raw"
mkfs.ext4 -q -F -L rootfs -m 1 -O ^metadata_csum_seed,^orphan_file -E lazy_itable_init=0,lazy_journal_init=0 "$W/new.raw"
mount -o loop "$W/new.raw" "$M"
rsync -aHAX --numeric-ids "$R"/ "$M"/
[ "$(rsync -aHAXnic --numeric-ids --delete --exclude=/lost+found "$R"/ "$M"/ | wc -l)" = 0 ]
sync; umount "$M"
e2fsck -fn "$W/new.raw"
python3 "$SP" build "$W/new.raw" "$W/rootfs.img"
python3 "$SP" expand "$W/rootfs.img" "$W/test.raw" a5
e2fsck -fn "$W/test.raw" >/dev/null && echo "sparse image OK (free blocks = junk, e2fsck clean)"
rm -f "$W/test.raw"
mkdir -p "$OUT"; pigz -9 -n -c "$W/rootfs.img" > "$OUT/rootfs.img.gz"
[ "$(stat -c %s "$OUT/rootfs.img.gz")" -lt 104857600 ] || { echo "rootfs.img.gz is over 100 MiB - GitHub will not accept it" >&2; exit 1; }
(cd "$W" && sha256sum rootfs.img) > "$OUT/rootfs.img.sha256"
echo "$SIZE" > "$OUT/rootfs.size"
SUM=$(pigz -dc "$OUT/rootfs.img.gz" | sha256sum)
[ "${SUM%% *}" = "$(cut -d' ' -f1 "$OUT/rootfs.img.sha256")" ]
echo "the packed file unpacks to the same image"; du -h "$OUT/rootfs.img.gz"
