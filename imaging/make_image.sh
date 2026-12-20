#!/bin/bash
# =====================================================================
#  make_image.sh - make a small SD-card image of this running ZumoPi V02
#
#     sudo bash make_image.sh <output.img> [--xz]
#  e.g. sudo bash ~/WS_Zumo_V02/imaging/make_image.sh /media/pi/ZUMOIMG/zumopi_20261220.img
#
#  Run prepare_image.sh first. Writes the image to a USB stick (exFAT or ext4;
#  FAT32 cannot hold files over 4 GB). The image is only as big as the used
#  space plus a margin (about 9-10 GB), so it fits 16 GB cards and larger.
#
#  How: an empty image file gets the same partition table (same PARTUUIDs, so
#  cmdline.txt / fstab still match), new file systems, and a copy of the live
#  system with rsync. Then the IMAGE (not this Pi) is made ready for cloning:
#    - first boot service zumo-firstboot: grows the root partition to fill the
#      card, makes new SSH host keys and a new machine-id, then reboots once
#    - cloud-init disabled (it would re-apply Imager's first-boot settings and
#      re-create the netplan Wi-Fi file); its seed files removed from /boot
#    - NetworkManager leases / secret key, logs and shell history removed
#  --xz (optional) also writes a compressed <output>.img.xz (about 3 GB);
#  Raspberry Pi Imager flashes .img and .img.xz alike.
# =====================================================================
set -euo pipefail
OUT="${1:-}"; XZ=0; [ "${2:-}" = "--xz" ] && XZ=1
[ "$(id -u)" -eq 0 ] || { echo "run with sudo"; exit 1; }
[ -n "$OUT" ] && [[ "$OUT" == *.img ]] || { echo "usage: sudo bash make_image.sh <output.img> [--xz]"; exit 1; }
OUTDIR=$(cd "$(dirname "$OUT")" && pwd) || { echo "folder $(dirname "$OUT") not found"; exit 1; }
OUT="$OUTDIR/$(basename "$OUT")"
[ -e "$OUT" ] && { echo "$OUT exists - choose another name"; exit 1; }
for t in sfdisk losetup mkfs.vfat mkfs.ext4 rsync e2fsck; do command -v $t >/dev/null || { echo "missing tool: $t"; exit 1; }; done

ROOTDEV=$(findmnt -no SOURCE /)
DISK=/dev/$(lsblk -no PKNAME "$ROOTDEV")
[ "$(findmnt -no SOURCE --target "$OUTDIR")" != "$ROOTDEV" ] \
  || { echo "the image must go to a USB stick, not to the SD card itself"; exit 1; }

DUMP=$(sfdisk --dump "$DISK")
LABELID=$(sed -n 's/^label-id: //p' <<<"$DUMP")
P1=$(grep -E "^${DISK}p?1 " <<<"$DUMP"); P2=$(grep -E "^${DISK}p?2 " <<<"$DUMP")
P1START=$(sed -E 's/.*start= *([0-9]+).*/\1/' <<<"$P1"); P1SIZE=$(sed -E 's/.*size= *([0-9]+).*/\1/' <<<"$P1")
P2START=$(sed -E 's/.*start= *([0-9]+).*/\1/' <<<"$P2")
USED_MB=$(( $(df --output=used -k / | tail -1) / 1024 ))
ROOT_MB=$(( USED_MB * 115 / 100 + 1024 ))           # used + 15 % + 1 GB (grows to the card on first boot)
TOTAL=$(( P2START + ROOT_MB * 2048 ))
FREE_MB=$(( $(df --output=avail -k "$OUTDIR" | tail -1) / 1024 ))
echo "  disk $DISK (label-id $LABELID), used ${USED_MB} MB -> image $(( TOTAL / 2048 )) MB, free on target ${FREE_MB} MB"
[ $FREE_MB -gt $(( TOTAL / 2048 + 200 )) ] || { echo "not enough space on the target"; exit 1; }

MNT=$(mktemp -d /mnt/zumoimg.XXXX); LOOP=""
cleanup() {
  sync
  umount "$MNT/boot/firmware" 2>/dev/null || true; umount "$MNT" 2>/dev/null || true
  [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null || true
  rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

echo "== 1/4 image file + partitions"
truncate -s $(( TOTAL * 512 )) "$OUT"
sfdisk -q "$OUT" <<EOF
label: dos
label-id: $LABELID
unit: sectors
start=$P1START, size=$P1SIZE, type=c
start=$P2START, type=83
EOF
LOOP=$(losetup -fP --show "$OUT")
mkfs.vfat -F 32 -n bootfs "${LOOP}p1" >/dev/null
mkfs.ext4 -q -L rootfs "${LOOP}p2"
mount "${LOOP}p2" "$MNT"; mkdir -p "$MNT/boot/firmware"; mount "${LOOP}p1" "$MNT/boot/firmware"

echo "== 2/4 copying the system (rsync, several minutes)"
rsync -aHAXx --numeric-ids \
  --exclude='/proc/*' --exclude='/sys/*' --exclude='/dev/*' --exclude='/run/*' --exclude='/tmp/*' \
  --exclude='/mnt/*' --exclude='/media/*' --exclude='/lost+found' --exclude='/var/swap' \
  --exclude='/var/cache/apt/archives/*.deb' --exclude='/var/tmp/*' \
  / "$MNT/"
rsync -rt /boot/firmware/ "$MNT/boot/firmware/"

echo "== 3/4 making the image ready for cloning"
R="$MNT"
# first-boot service (grow root partition, new SSH keys + machine-id, reboot once)
cat > "$R/usr/local/sbin/zumo-firstboot.sh" <<'EOS'
#!/bin/bash
# zumo-firstboot: runs once on a freshly flashed ZumoPi V02 card, then disables itself.
exec >>/var/log/zumo-firstboot.log 2>&1
echo "=== $(date '+%F %T') zumo-firstboot"
ROOTDEV=$(findmnt -no SOURCE /); DISK=/dev/$(lsblk -no PKNAME "$ROOTDEV"); PART=${ROOTDEV##*[!0-9]}
growpart "$DISK" "$PART" && resize2fs "$ROOTDEV" && echo "root partition grown to the card"
rm -f /etc/ssh/ssh_host_*_key* && ssh-keygen -A && echo "new SSH host keys"
rm -f /etc/machine-id /var/lib/dbus/machine-id && systemd-machine-id-setup && ln -sf /etc/machine-id /var/lib/dbus/machine-id \
  && echo "new machine-id"
rm -f /var/lib/NetworkManager/secret_key /var/lib/NetworkManager/*.lease
systemctl disable zumo-firstboot.service
echo "done - rebooting"
systemctl reboot
EOS
chmod 755 "$R/usr/local/sbin/zumo-firstboot.sh"
cat > "$R/etc/systemd/system/zumo-firstboot.service" <<'EOS'
[Unit]
Description=ZumoPi V02 first boot of a cloned card (grow partition, new SSH keys + machine-id)
Before=ssh.service sshd.service
After=systemd-remount-fs.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/zumo-firstboot.sh
[Install]
WantedBy=multi-user.target
EOS
mkdir -p "$R/etc/systemd/system/multi-user.target.wants"
ln -sf /etc/systemd/system/zumo-firstboot.service "$R/etc/systemd/system/multi-user.target.wants/zumo-firstboot.service"
# cloud-init off; its seed files (hashed password, Wi-Fi key) out of the boot partition
touch "$R/etc/cloud/cloud-init.disabled"
rm -f "$R/boot/firmware/user-data" "$R/boot/firmware/network-config" "$R/boot/firmware/meta-data"
sed -i -E 's/ ?ds=nocloud[^ ]*//' "$R/boot/firmware/cmdline.txt"
# per-machine state, logs, history
rm -f "$R"/var/lib/NetworkManager/*.lease "$R/var/lib/NetworkManager/secret_key" \
      "$R/var/lib/NetworkManager/timestamps" "$R/var/lib/NetworkManager/seen-bssids"
rm -rf "$R"/var/log/journal/* "$R"/home/pi/.bash_history "$R"/root/.bash_history
find "$R/var/log" -type f -exec truncate -s 0 {} +
echo "  first-boot service installed, cloud-init off, per-machine state removed"

echo "== 4/4 checking and closing"
umount "$MNT/boot/firmware"; umount "$MNT"
e2fsck -fy "${LOOP}p2" >/dev/null 2>&1 || true
losetup -d "$LOOP"; LOOP=""
sync
ls -lh "$OUT" | awk '{print "  image: "$NF"  "$5}'
if [ $XZ -eq 1 ]; then
  echo "  compressing (xz, all cores - takes a while)..."
  xz -T0 -k -6 "$OUT" && ls -lh "$OUT.xz" | awk '{print "  compressed: "$NF"  "$5}'
fi
echo "  Done. Flash with Raspberry Pi Imager (Use custom), see imaging/IMAGING.md"
