#!/usr/bin/env bash
set -Eeuo pipefail

# ==============================================================================
# Kali Linux Full Hardware + Full Kernel Modules (6.1.99) + U-Boot + extlinux
# Target: Orange Pi 5 Plus (RK3588) | Partition Layout: p1=EFI, p2=Boot, p3=Root(4.5G), p4=Swap(1G)
# Output: Auto-compressed .img.zst (~1.3 GB)
# ==============================================================================

if [[ $EUID -ne 0 ]]; then
  echo "ERROR: Please run as root (sudo bash $0)"
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
WORK_DIR="/home/cloner/build_image_opi5plus"
SRC_DIR="${WORK_DIR}/src"
STATE_DIR="${WORK_DIR}/state"
ROOTFS_DIR="${WORK_DIR}/rootfs_kali_uboot"
MNT_DIR="${WORK_DIR}/mnt"
OUT_DIR="/home/cloner"
IMG_RAW="${WORK_DIR}/Kali-OrangePi5Plus-RK3588-1.0-KALI-FULL-HW-UBOOT.img"
IMG_ZST="${OUT_DIR}/Kali-OrangePi5Plus-RK3588-1.0-KALI-FULL-HW-UBOOT.img.zst"

KALI_MIRROR="https://mirror.karneval.cz/pub/linux/kali"
UBOOT_REPO="https://github.com/orangepi-xunlong/u-boot-orangepi.git"
UBOOT_BRANCH="v2017.09-rk3588"
RKBIN_REPO="https://github.com/orangepi-xunlong/rkbin.git"
KERNEL_REPO="https://github.com/orangepi-xunlong/linux-orangepi.git"
KERNEL_BRANCH="orange-pi-6.1-rk35xx"
FIRMWARE_REPO="https://github.com/orangepi-xunlong/firmware.git"

mkdir -p "${WORK_DIR}" "${SRC_DIR}" "${STATE_DIR}" "${ROOTFS_DIR}" "${MNT_DIR}" "${OUT_DIR}"
cd "${WORK_DIR}"

cleanup() {
  umount -R -l "${MNT_DIR}" 2>/dev/null || true
  losetup -D 2>/dev/null || true
}
trap cleanup EXIT

echo "=================================================================="
echo "[1/7] Installing Build Dependencies & Tools..."
echo "=================================================================="
if [[ ! -f "${STATE_DIR}/01_deps.done" ]]; then
  apt-get update
  apt-get install -y --no-install-recommends \
    build-essential bc bison flex libssl-dev libncurses-dev libelf-dev \
    dwarves cpio kmod git wget curl rsync parted gdisk dosfstools e2fsprogs \
    debootstrap qemu-user-static binfmt-support arch-test u-boot-tools \
    device-tree-compiler python3 python3-dev python3-setuptools python3-pyelftools \
    swig zstd xz-utils coreutils util-linux ca-certificates gnupg
  touch "${STATE_DIR}/01_deps.done"
else
  echo "[SKIP] Dependencies already installed."
fi

echo "=================================================================="
echo "[2/7] Fetching Kernel 6.1, U-Boot & Firmware Sources..."
echo "=================================================================="
if [[ ! -f "${STATE_DIR}/02_fetch.done" ]]; then
  if [[ ! -d "${SRC_DIR}/linux-orangepi/.git" ]]; then
    git clone --depth=1 -b "${KERNEL_BRANCH}" "${KERNEL_REPO}" "${SRC_DIR}/linux-orangepi"
  fi
  if [[ ! -d "${SRC_DIR}/orangepi-firmware/.git" ]]; then
    git clone --depth=1 "${FIRMWARE_REPO}" "${SRC_DIR}/orangepi-firmware"
  fi
  touch "${STATE_DIR}/02_fetch.done"
else
  echo "[SKIP] Kernel & Firmware sources already fetched."
fi

if [[ ! -d "${SRC_DIR}/u-boot-orangepi/.git" ]]; then
  git clone --depth=1 -b "${UBOOT_BRANCH}" "${UBOOT_REPO}" "${SRC_DIR}/u-boot-orangepi"
fi
if [[ ! -d "${SRC_DIR}/rkbin/.git" ]]; then
  git clone --depth=1 "${RKBIN_REPO}" "${SRC_DIR}/rkbin"
fi

echo "=================================================================="
echo "[3/7] Compiling Full-Hardware Kernel 6.1.99 + ALL Kernel Modules..."
echo "=================================================================="
cd "${SRC_DIR}/linux-orangepi"
if [[ ! -f "${STATE_DIR}/03_compile.done" ]]; then
  make ARCH=arm64 rockchip_linux_defconfig

  # Enable 100% Hardware Features: NPU, VPU, GPU, HDMI-In/Out, USB3, WiFi Monitor/Injection, CAN, I2C, SPI, PWM, NVMe, ZRAM, Containers
  ./scripts/config --enable CONFIG_LOCALVERSION_AUTO
  ./scripts/config --set-str CONFIG_LOCALVERSION ""
  ./scripts/config --enable CONFIG_ROCKCHIP_RKNPU
  ./scripts/config --enable CONFIG_ROCKCHIP_RKNPU_DRM_GEM
  ./scripts/config --enable CONFIG_DRM_ROCKCHIP
  ./scripts/config --enable CONFIG_DRM_PANFROST
  ./scripts/config --enable CONFIG_MALI_MIDGARD
  ./scripts/config --enable CONFIG_MALI_CSF_SUPPORT
  ./scripts/config --enable CONFIG_VIDEO_ROCKCHIP_RGA
  ./scripts/config --enable CONFIG_VIDEO_ROCKCHIP_MPP
  ./scripts/config --enable CONFIG_VIDEO_ROCKCHIP_HDMIRX
  ./scripts/config --enable CONFIG_USB_XHCI_HCD
  ./scripts/config --enable CONFIG_USB_DWC3
  ./scripts/config --enable CONFIG_USB_DWC3_ROCKCHIP
  ./scripts/config --enable CONFIG_TYPEC
  ./scripts/config --enable CONFIG_TYPEC_TCPM
  ./scripts/config --enable CONFIG_TYPEC_FUSB302
  ./scripts/config --enable CONFIG_PCIE_ROCKCHIP_DW_HOST
  ./scripts/config --enable CONFIG_BLK_DEV_NVME
  ./scripts/config --enable CONFIG_R8169
  ./scripts/config --enable CONFIG_CFG80211
  ./scripts/config --enable CONFIG_CFG80211_WEXT
  ./scripts/config --enable CONFIG_MAC80211
  ./scripts/config --enable CONFIG_MAC80211_MESH
  ./scripts/config --enable CONFIG_NL80211_TESTMODE
  ./scripts/config --enable CONFIG_WIRELESS_EXT
  ./scripts/config --enable CONFIG_RFKILL
  ./scripts/config --enable CONFIG_BT
  ./scripts/config --enable CONFIG_BT_RFCOMM
  ./scripts/config --enable CONFIG_BT_BNEP
  ./scripts/config --enable CONFIG_BT_HIDP
  ./scripts/config --enable CONFIG_BT_HCIBTUSB
  ./scripts/config --enable CONFIG_BT_HCIUART
  ./scripts/config --enable CONFIG_CAN
  ./scripts/config --enable CONFIG_CAN_RAW
  ./scripts/config --enable CONFIG_CAN_BCM
  ./scripts/config --enable CONFIG_CAN_DEV
  ./scripts/config --enable CONFIG_I2C_CHARDEV
  ./scripts/config --enable CONFIG_SPI_SPIDEV
  ./scripts/config --enable CONFIG_GPIO_SYSFS
  ./scripts/config --enable CONFIG_PWM_SYSFS
  ./scripts/config --enable CONFIG_ZRAM
  ./scripts/config --enable CONFIG_ZSMALLOC
  ./scripts/config --enable CONFIG_CRYPTO_LZ4
  ./scripts/config --enable CONFIG_CRYPTO_ZSTD
  ./scripts/config --enable CONFIG_USB_SERIAL
  ./scripts/config --enable CONFIG_USB_SERIAL_CH341
  ./scripts/config --enable CONFIG_USB_SERIAL_CP210X
  ./scripts/config --enable CONFIG_USB_SERIAL_FTDI_SIO
  ./scripts/config --enable CONFIG_USB_NET_DRIVERS
  ./scripts/config --enable CONFIG_USB_USBNET
  ./scripts/config --enable CONFIG_USB_NET_RNDIS_HOST
  ./scripts/config --enable CONFIG_USB_NET_CDCETHER
  ./scripts/config --enable CONFIG_RTL8812AU
  ./scripts/config --enable CONFIG_RTL8821CU
  ./scripts/config --enable CONFIG_RTL88X2BU
  ./scripts/config --enable CONFIG_MT7921E
  ./scripts/config --enable CONFIG_MT7921U
  ./scripts/config --enable CONFIG_IWLWIFI
  ./scripts/config --enable CONFIG_IWLMVM
  ./scripts/config --enable CONFIG_ATH9K_HTC
  ./scripts/config --enable CONFIG_RT2800USB
  ./scripts/config --enable CONFIG_CGROUPS
  ./scripts/config --enable CONFIG_NAMESPACES
  ./scripts/config --enable CONFIG_OVERLAY_FS
  ./scripts/config --enable CONFIG_BRIDGE
  ./scripts/config --enable CONFIG_VETH
  ./scripts/config --enable CONFIG_NETFILTER_ADVANCED

  # Enable ALL remaining unset hardware/driver options as loadable modules (=m)
  make ARCH=arm64 olddefconfig
  scripts/config --file .config -l | true
  sed -i 's/^# \(CONFIG_[A-Z0-9_]*\) is not set$/\1=m/' .config
  # Re-enforce critical built-in core options & disable incompatible debug/arch options
  ./scripts/config --enable CONFIG_LOCALVERSION_AUTO
  ./scripts/config --set-str CONFIG_LOCALVERSION ""
  ./scripts/config --disable CONFIG_GCOV_KERNEL
  ./scripts/config --disable CONFIG_KASAN
  ./scripts/config --disable CONFIG_UBSAN
  ./scripts/config --disable CONFIG_DEBUG_INFO
  ./scripts/config --disable CONFIG_COMPILE_TEST
  ./scripts/config --disable CONFIG_CPU_BIG_ENDIAN
  ./scripts/config --disable CONFIG_STRICT_DEVMEM
  ./scripts/config --disable CONFIG_IO_STRICT_DEVMEM
  ./scripts/config --enable CONFIG_CRYPTO_LZ4
  ./scripts/config --enable CONFIG_CRYPTO_ZSTD
  ./scripts/config --enable CONFIG_EXT4_FS
  ./scripts/config --enable CONFIG_VFAT_FS
  ./scripts/config --enable CONFIG_NLS_CODEPAGE_437
  ./scripts/config --enable CONFIG_NLS_ISO8859_1
  ./scripts/config --enable CONFIG_BLK_DEV_NVME
  ./scripts/config --enable CONFIG_MMC_DW
  ./scripts/config --enable CONFIG_MMC_SDHCI
  ./scripts/config --enable CONFIG_USB_XHCI_HCD
  ./scripts/config --enable CONFIG_USB_DWC3
  ./scripts/config --enable CONFIG_DRM_ROCKCHIP
  make ARCH=arm64 olddefconfig

  make -j"$(nproc)" ARCH=arm64 Image modules dtbs
  KVER=$(make -s ARCH=arm64 kernelrelease)
  echo "${KVER}" > "${STATE_DIR}/kernel_version.txt"
  touch "${STATE_DIR}/03_compile.done"
else
  KVER=$(cat "${STATE_DIR}/kernel_version.txt")
  echo "[SKIP] Kernel ${KVER} already compiled."
fi

echo "=================================================================="
echo "[4/7] Compiling U-Boot Bootloader for Orange Pi 5 Plus (RK3588)..."
echo "=================================================================="
if [[ ! -f "${STATE_DIR}/04_uboot.done" ]]; then
  cd "${SRC_DIR}/u-boot-orangepi"
  BL31=$(find "${SRC_DIR}/rkbin" -name "rk3588_bl31_v*.elf" | sort -V | tail -n 1)
  TPL=$(find "${SRC_DIR}/rkbin" -name "rk3588_ddr_lp4_2112MHz_lp5_2736MHz_v*.bin" | sort -V | tail -n 1)
  if [[ -z "${BL31}" || -z "${TPL}" ]]; then
    BL31=$(find "${SRC_DIR}/rkbin" -name "*rk3588*bl31*.elf" | head -n 1)
    TPL=$(find "${SRC_DIR}/rkbin" -name "*rk3588*ddr*.bin" | head -n 1)
  fi
  echo "Using BL31: ${BL31}"
  echo "Using DDR TPL: ${TPL}"
  make distclean
  make orangepi_5_plus_defconfig
  make -j"$(nproc)" BL31="${BL31}" spl/u-boot-spl.bin u-boot.dtb u-boot.itb
  ./tools/mkimage -n rk3588 -T rksd -d "${TPL}":spl/u-boot-spl.bin idbloader.img
  cp -f idbloader.img "${WORK_DIR}/idbloader.img"
  cp -f u-boot.itb "${WORK_DIR}/u-boot.itb"
  touch "${STATE_DIR}/04_uboot.done"
else
  echo "[SKIP] U-Boot binaries (idbloader.img & u-boot.itb) already compiled."
fi

echo "=================================================================="
echo "[5/7] Building Kali Linux ARM64 RootFS + Full Desktop & Tools..."
echo "=================================================================="
if [[ ! -f "${STATE_DIR}/05_rootfs.done" ]]; then
  rm -rf "${ROOTFS_DIR}"
  mkdir -p "${ROOTFS_DIR}"
  stdbuf -oL -eL debootstrap --arch=arm64 --foreign kali-rolling "${ROOTFS_DIR}" "${KALI_MIRROR}"

  mkdir -p "${ROOTFS_DIR}/usr/bin"
  cp -f /usr/bin/qemu-aarch64-static "${ROOTFS_DIR}/usr/bin/" 2>/dev/null || true

  mount -t proc /proc "${ROOTFS_DIR}/proc"
  mount --rbind /sys "${ROOTFS_DIR}/sys"
  mount --rbind /dev "${ROOTFS_DIR}/dev"

  stdbuf -oL -eL chroot "${ROOTFS_DIR}" /debootstrap/debootstrap --second-stage

  cat > "${ROOTFS_DIR}/etc/apt/sources.list" <<EOF
deb ${KALI_MIRROR} kali-rolling main contrib non-free non-free-firmware
EOF

  echo "kali-opi5plus" > "${ROOTFS_DIR}/etc/hostname"
  cat > "${ROOTFS_DIR}/etc/hosts" <<EOF
127.0.0.1   localhost
127.0.1.1   kali-opi5plus
::1         localhost ip6-localhost ip6-loopback
EOF

  stdbuf -oL -eL chroot "${ROOTFS_DIR}" /bin/bash -c "
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y --no-install-recommends \
      kali-linux-core kali-desktop-xfce xorg xserver-xorg-video-fbdev \
      dbus-x11 network-manager openssh-server sudo curl wget git vim nano \
      htop net-tools wireless-tools iw wpasupplicant rfkill bluetooth bluez \
      usbutils pciutils parted cloud-guest-utils gdisk zram-tools \
      tigervnc-standalone-server tigervnc-common firmware-linux-free \
      aircrack-ng nmap tcpdump wireshark-common macchanger reaver bully \
      pixiewps hcxdumptool hcxtools kismet can-utils i2c-tools spi-tools \
      python3 python3-pip
    apt-get clean
    rm -rf /var/lib/apt/lists/*
  "

  # Install Kernel Modules & Firmware into RootFS
  cd "${SRC_DIR}/linux-orangepi"
  make ARCH=arm64 INSTALL_MOD_PATH="${ROOTFS_DIR}" modules_install
  mkdir -p "${ROOTFS_DIR}/lib/firmware"
  cp -rf "${SRC_DIR}/orangepi-firmware/"* "${ROOTFS_DIR}/lib/firmware/" 2>/dev/null || true

  # Configure Xorg fbdev + VNC + Users + Auto-Resize Helper
  mkdir -p "${ROOTFS_DIR}/etc/X11/xorg.conf.d"
  cat > "${ROOTFS_DIR}/etc/X11/xorg.conf.d/20-fbdev.conf" <<EOF
Section "Device"
    Identifier  "Rockchip FBDEV"
    Driver      "fbdev"
    Option      "fbdev" "/dev/fb0"
EndSection
EOF

  chroot "${ROOTFS_DIR}" /bin/bash -c "
    id -u cloner >/dev/null 2>&1 || useradd -m -G sudo,video,audio,render,input,netdev,plugdev,dialout -s /bin/bash cloner
    echo 'root:farzad' | chpasswd
    echo 'cloner:farzad' | chpasswd
    echo 'cloner ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/cloner
    chmod 0440 /etc/sudoers.d/cloner
    mkdir -p /home/cloner/.vnc
    echo 'farzad' | vncpasswd -f > /home/cloner/.vnc/passwd
    chmod 600 /home/cloner/.vnc/passwd
    chown -R cloner:cloner /home/cloner/.vnc
    systemctl enable NetworkManager ssh lightdm bluetooth 2>/dev/null || true
  "

  umount -R -l "${ROOTFS_DIR}/proc" "${ROOTFS_DIR}/sys" "${ROOTFS_DIR}/dev" 2>/dev/null || true
  touch "${STATE_DIR}/05_rootfs.done"
else
  echo "[SKIP] Kali RootFS already built."
fi

echo "=================================================================="
echo "[6/7] Creating 7GB Image (p1=EFI, p2=Boot, p3=Root 4.5G, p4=Swap 1G) + U-Boot..."
echo "=================================================================="
KVER=$(cat "${STATE_DIR}/kernel_version.txt")
rm -f "${IMG_RAW}" "${IMG_ZST}"
truncate -s 7G "${IMG_RAW}"

# Partition Layout:
# Reserve sectors 34..32767 (16MB) for U-Boot idbloader.img & u-boot.itb
# p1: 512M EFI (FAT32)
# p2: 1G Boot (EXT4)
# p3: 4.5G Root (EXT4)
# p4: Remaining (~1G) Swap
sgdisk --zap-all "${IMG_RAW}"
sgdisk -n 1:32768:+512M -t 1:EF00 -c 1:"EFI" "${IMG_RAW}"
sgdisk -n 2:0:+1024M   -t 2:8300 -c 2:"BOOT" "${IMG_RAW}"
sgdisk -n 3:0:+4608M   -t 3:8300 -c 3:"KALI_ROOT" "${IMG_RAW}"
sgdisk -n 4:0:0        -t 4:8200 -c 4:"KALI_SWAP" "${IMG_RAW}"

# Write U-Boot Bootloader to reserved sectors before p1
dd if="${WORK_DIR}/idbloader.img" of="${IMG_RAW}" seek=64 conv=notrunc,fsync status=none
dd if="${WORK_DIR}/u-boot.itb" of="${IMG_RAW}" seek=16384 conv=notrunc,fsync status=none

LOOP=$(losetup -fP --show "${IMG_RAW}")
mkfs.vfat -F 32 -n "EFI" "${LOOP}p1"
mkfs.ext4 -F -L "BOOT" "${LOOP}p2"
mkfs.ext4 -F -L "KALI_ROOT" "${LOOP}p3"
mkswap -L "KALI_SWAP" "${LOOP}p4"

UUID_EFI=$(blkid -s UUID -o value "${LOOP}p1")
UUID_BOOT=$(blkid -s UUID -o value "${LOOP}p2")
UUID_ROOT=$(blkid -s UUID -o value "${LOOP}p3")
UUID_SWAP=$(blkid -s UUID -o value "${LOOP}p4")

mkdir -p "${MNT_DIR}"
mount "${LOOP}p3" "${MNT_DIR}"
mkdir -p "${MNT_DIR}/boot"
mount "${LOOP}p2" "${MNT_DIR}/boot"
mkdir -p "${MNT_DIR}/boot/efi"
mount "${LOOP}p1" "${MNT_DIR}/boot/efi"

echo "Syncing RootFS into p3 (KALI_ROOT)..."
rsync -aHAX --info=progress2 "${ROOTFS_DIR}/" "${MNT_DIR}/"

# Install Kernel Image, System.map, Config, DTBs & extlinux.conf into p2 (/boot)
cd "${SRC_DIR}/linux-orangepi"
cp -f "arch/arm64/boot/Image" "${MNT_DIR}/boot/vmlinuz-${KVER}"
cp -f ".config" "${MNT_DIR}/boot/config-${KVER}"
cp -f "System.map" "${MNT_DIR}/boot/System.map-${KVER}"
mkdir -p "${MNT_DIR}/boot/dtbs/${KVER}/rockchip" "${MNT_DIR}/boot/dtb/rockchip"
cp -f arch/arm64/boot/dts/rockchip/*.dtb "${MNT_DIR}/boot/dtbs/${KVER}/rockchip/"
cp -f arch/arm64/boot/dts/rockchip/rk3588-orangepi-5-plus.dtb "${MNT_DIR}/boot/dtb/rockchip/"

# Generate initramfs inside chroot
mount -t proc /proc "${MNT_DIR}/proc"
mount --rbind /sys "${MNT_DIR}/sys"
mount --rbind /dev "${MNT_DIR}/dev"
chroot "${MNT_DIR}" update-initramfs -c -k "${KVER}"
umount -R -l "${MNT_DIR}/proc" "${MNT_DIR}/sys" "${MNT_DIR}/dev" 2>/dev/null || true

# Configure U-Boot extlinux.conf
mkdir -p "${MNT_DIR}/boot/extlinux"
cat > "${MNT_DIR}/boot/extlinux/extlinux.conf" <<EOF
timeout 30
default Kali-OPI5Plus-6.1

label Kali-OPI5Plus-6.1
    kernel /vmlinuz-${KVER}
    initrd /initrd.img-${KVER}
    fdt /dtbs/${KVER}/rockchip/rk3588-orangepi-5-plus.dtb
    append root=UUID=${UUID_ROOT} rw rootwait console=ttyS2,1500000 console=tty1 video=HDMI-A-1:1920x1080@60 cgroup_enable=cpuset cgroup_memory=1 cgroup_enable=memory swapaccount=1
EOF

# Configure /etc/fstab with p1=EFI, p2=Boot, p3=Root, p4=Swap
cat > "${MNT_DIR}/etc/fstab" <<EOF
UUID=${UUID_ROOT}  /          ext4  defaults,noatime,errors=remount-ro  0  1
UUID=${UUID_BOOT}  /boot      ext4  defaults,noatime                    0  2
UUID=${UUID_EFI}   /boot/efi  vfat  umask=0077                          0  1
UUID=${UUID_SWAP}  none       swap  sw                                  0  0
EOF

sync
umount -R -l "${MNT_DIR}"
losetup -d "${LOOP}"

echo "=================================================================="
echo "[7/7] Compressing Final Image with ZSTD & Cleaning Raw Image..."
echo "=================================================================="
zstd -T0 -6 --sparse "${IMG_RAW}" -o "${IMG_ZST}"
rm -f "${IMG_RAW}"

echo "=================================================================="
echo "SUCCESS! Full-Hardware Kali U-Boot Image Ready:"
ls -lh "${IMG_ZST}"
echo "Users: root / cloner | Password: farzad | VNC Password: farzad"
echo "=================================================================="
