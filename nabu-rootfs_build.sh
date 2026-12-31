#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "rootfs can only be built as root"
  exit 1
fi

VERSION="${VERSION:-24.04.1}"
KERNEL_VER="${2:-6.7-working}"
DEB_DIR="${DEB_DIR:-/home/runner/work/ubuntu-xiaomi-nabu/ubuntu-xiaomi-nabu/xiaomi-nabu-debs_${KERNEL_VER}}"

TARBALL="ubuntu-base-${VERSION}-base-arm64.tar.gz"
BASE_URL="https://cdimage.ubuntu.com/ubuntu-base/releases/${VERSION}/release/${TARBALL}"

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
  wget -q --show-progress "$BASE_URL" -O "$TARBALL"
fi
tar -xzf "$TARBALL" -C rootdir

# 确认基础系统真的解压进来了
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

NEED_LOCAL_QEMU=0
if ! uname -m | grep -q aarch64; then
  if [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] && [ ! -e /proc/sys/fs/binfmt_misc/aarch64 ]; then
    wget -q https://github.com/multiarch/qemu-user-static/releases/download/v7.2.0-1/qemu-aarch64-static
    install -m755 qemu-aarch64-static rootdir/
    printf ':aarch64:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xb7:\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff:/qemu-aarch64-static:' > /proc/sys/fs/binfmt_misc/register
    NEED_LOCAL_QEMU=1
  fi
fi

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export DEBIAN_FRONTEND=noninteractive

chroot rootdir apt-get update
chroot rootdir apt-get upgrade -y
chroot rootdir apt-get install -y bash-completion sudo openssh-server nano u-boot-tools- "${1:-}"
chroot rootdir apt-get install -y rmtfs protection-domain-mapper tqftpserv || true

if [ -f rootdir/lib/systemd/system/pd-mapper.service ]; then
  sed -i '/ConditionKernelVersion/d' rootdir/lib/systemd/system/pd-mapper.service
fi

if compgen -G "${DEB_DIR}/*-xiaomi-nabu.deb" >/dev/null 2>&1; then
  cp ${DEB_DIR}/*-xiaomi-nabu.deb rootdir/tmp/
  chroot rootdir dpkg -i /tmp/*-xiaomi-nabu.deb || true
  rm -f rootdir/tmp/*-xiaomi-nabu.deb
elif compgen -G "./*-xiaomi-nabu.deb" >/dev/null 2>&1; then
  cp ./*-xiaomi-nabu.deb rootdir/tmp/
  chroot rootdir dpkg -i /tmp/*-xiaomi-nabu.deb || true
  rm -f rootdir/tmp/*-xiaomi-nabu.deb
fi

chroot rootdir apt-get install -y grub-efi-arm64 || true

if [ -f rootdir/etc/default/grub ]; then
  sed -i 's/^#GRUB_DISABLE_OS_PROBER=false/GRUB_DISABLE_OS_PROBER=false/' rootdir/etc/default/grub
  sed -i 's/GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"/GRUB_CMDLINE_LINUX_DEFAULT=""/' rootdir/etc/default/grub
fi

cat <<'EOF' > rootdir/etc/fstab
PARTLABEL=linux / ext4 errors=remount-ro,x-systemd.growfs 0 1
PARTLABEL=esp /boot/efi vfat umask=0077 0 1
EOF

mkdir -p rootdir/var/lib/gdm
touch rootdir/var/lib/gdm/run-initial-setup

chroot rootdir apt-get clean

if [ "$NEED_LOCAL_QEMU" -eq 1 ]; then
  echo -1 > /proc/sys/fs/binfmt_misc/aarch64 2>/dev/null || true
  rm -f rootdir/qemu-aarch64-static qemu-aarch64-static
fi

cleanup
rmdir rootdir 2>/dev/null || true

echo 'cmdline for legacy boot: "root=PARTLABEL=linux"'
7zz a -mx=1 rootfs.7z rootfs.img
