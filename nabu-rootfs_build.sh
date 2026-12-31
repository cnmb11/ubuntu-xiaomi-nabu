#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "rootfs can only be built as root"
  exit 1
fi

KERNEL_VER="${2:-6.7-working}"
DEB_DIR="${DEB_DIR:-/home/runner/work/ubuntu-xiaomi-nabu/ubuntu-xiaomi-nabu/xiaomi-nabu-debs_${KERNEL_VER}}"

TARBALL="ubuntu-base-24.04.5-base-arm64.tar.gz"
BASE_URL="https://cdimage.ubuntu.com/ubuntu-base/releases/noble/release/${TARBALL}"

cleanup() {
  set +e
  for m in rootdir/dev/pts rootdir/dev rootdir/proc rootdir/sys rootdir; do
    mountpoint -q "$m" 2>/dev/null && umount -lf "$m"
  done
}
trap cleanup EXIT

truncate -s 6G rootfs.img
mkfs.ext4 -F rootfs.img
mkdir -p rootdir
mount -o loop rootfs.img rootdir

if [ ! -s "$TARBALL" ]; then
  wget --retry-connrefused --tries=5 --waitretry=5 -O "$TARBALL" "$BASE_URL"
fi

# 确认确实是合法 gzip 归档，防止 404/HTML 误写进 rootfs
gzip -t "$TARBALL"
tar -xzf "$TARBALL" -C rootdir
test -x rootdir/usr/bin/apt || test -x rootdir/bin/apt

mount --bind /dev rootdir/dev
mount --bind /dev/pts rootdir/dev/pts
mount --bind /proc rootdir/proc
mount --bind /sys rootdir/sys

printf "nameserver 1.1.1.1\n" > rootdir/etc/resolv.conf
printf "xiaomi-nabu\n" > rootdir/etc/hostname
cat <<'EOF' > rootdir/etc/hosts
127.0.0.1 localhost
127.0.1.1 xiaomi-nabu
EOF

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH
export DEBIAN_FRONTEND=noninteractive

chroot rootdir apt-get update
chroot rootdir apt-get upgrade -y
chroot rootdir apt-get install -y bash-completion sudo openssh-server nano u-boot-tools- "${1:-}"
chroot rootdir apt-get install -y rmtfs protection-domain-mapper tqftpserv || true

if [ -f rootdir/lib/systemd/system/pd-mapper.service ]; then
  sed -i '/ConditionKernelVersion/d' rootdir/lib/systemd/system/pd-mapper.service
fi

shopt -s nullglob
debs=("${DEB_DIR}"/*-xiaomi-nabu.deb ./*-xiaomi-nabu.deb)
if [ "${#debs[@]}" -gt 0 ]; then
  cp "${debs[@]}" rootdir/tmp/
  chroot rootdir dpkg -i /tmp/*-xiaomi-nabu.deb || true
  rm -f rootdir/tmp/*-xiaomi-nabu.deb
fi
shopt -u nullglob

chroot rootdir apt-get install -y grub-efi-arm64 || true

cat <<'EOF' > rootdir/etc/fstab
PARTLABEL=linux / ext4 errors=remount-ro,x-systemd.growfs 0 1
PARTLABEL=esp /boot/efi vfat umask=0077 0 1
EOF

mkdir -p rootdir/var/lib/gdm
touch rootdir/var/lib/gdm/run-initial-setup
chroot rootdir apt-get clean

cleanup
rmdir rootdir 2>/dev/null || true

7zz a -mx=1 rootfs.7z rootfs.img
