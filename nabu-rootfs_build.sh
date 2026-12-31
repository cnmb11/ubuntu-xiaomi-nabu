#!/usr/bin/env bash
set -e

if [ "$(id -u)" -ne 0 ]; then
  echo "rootfs can only be built as root"
  exit 1
fi

VERSION="24.04"
KERNEL_VER="${2:-6.7-working}"
DEB_DIR="${DEB_DIR:-/home/runner/work/ubuntu-xiaomi-nabu/ubuntu-xiaomi-nabu/xiaomi-nabu-debs_${KERNEL_VER}}"

truncate -s 6G rootfs.img
mkfs.ext4 -F rootfs.img
mkdir -p rootdir
mount -o loop rootfs.img rootdir

# 先试 24.04 官方 base 归档；若 404 再看日志里具体 URL
wget -c "https://cdimage.ubuntu.com/ubuntu-base/releases/${VERSION}/release/ubuntu-base-${VERSION}-base-arm64.tar.gz" || true
ls -lh ubuntu-base-*-base-arm64.tar.gz
tar xzf ubuntu-base-*-base-arm64.tar.gz -C rootdir

mount --bind /dev rootdir/dev
mount --bind /dev/pts rootdir/dev/pts
mount --bind /proc rootdir/proc
mount --bind /sys rootdir/sys

printf "nameserver 1.1.1.1\n" > rootdir/etc/resolv.conf
printf "xiaomi-nabu\n" > rootdir/etc/hostname
printf "127.0.0.1 localhost\n127.0.1.1 xiaomi-nabu\n" > rootdir/etc/hosts

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH
export DEBIAN_FRONTEND=noninteractive

chroot rootdir apt-get update
chroot rootdir apt-get upgrade -y
chroot rootdir apt-get install -y bash-completion sudo openssh-server nano u-boot-tools- "${1:-}"
chroot rootdir apt-get install -y rmtfs protection-domain-mapper tqftpserv || true

if [ -f rootdir/lib/systemd/system/pd-mapper.service ]; then
  sed -i '/ConditionKernelVersion/d' rootdir/lib/systemd/system/pd-mapper.service
fi

if ls "${DEB_DIR}"/*-xiaomi-nabu.deb >/dev/null 2>&1; then
  cp "${DEB_DIR}"/*-xiaomi-nabu.deb rootdir/tmp/
  chroot rootdir dpkg -i /tmp/*-xiaomi-nabu.deb || true
  rm -f rootdir/tmp/*-xiaomi-nabu.deb
elif ls ./*-xiaomi-nabu.deb >/dev/null 2>&1; then
  cp ./*-xiaomi-nabu.deb rootdir/tmp/
  chroot rootdir dpkg -i /tmp/*-xiaomi-nabu.deb || true
  rm -f rootdir/tmp/*-xiaomi-nabu.deb
fi

chroot rootdir apt-get install -y grub-efi-arm64 || true

cat <<'EOF' > rootdir/etc/fstab
PARTLABEL=linux / ext4 errors=remount-ro,x-systemd.growfs 0 1
PARTLABEL=esp /boot/efi vfat umask=0077 0 1
EOF

mkdir -p rootdir/var/lib/gdm
touch rootdir/var/lib/gdm/run-initial-setup
chroot rootdir apt-get clean

umount -lf rootdir/sys rootdir/proc rootdir/dev/pts rootdir/dev rootdir 2>/dev/null || true
rmdir rootdir 2>/dev/null || true

7zz a -mx=1 rootfs.7z rootfs.img
