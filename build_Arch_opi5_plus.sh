#!/usr/bin/env bash
set -Eeuo pipefail

WORK_DIR="/opt/build_image_opi5plus"
SRC_DIR="${WORK_DIR}/src"
ROOTFS_DIR="${WORK_DIR}/rootfs"
MNT_DIR="${WORK_DIR}/mnt"
STATE_DIR="${WORK_DIR}/state"
LOG_FILE="${WORK_DIR}/build_uboot.log"
ERR_FILE="${WORK_DIR}/LAST_ERROR.txt"
IMG_NAME="ArchLinux-OrangePi5Plus-RK3588-1.0-GNOME-UBOOT.img"
IMG_RAW="${WORK_DIR}/${IMG_NAME}"
IMG_ZST="${WORK_DIR}/${IMG_NAME}.zst"
ARCH_MIRROR="http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz"

mkdir -p "${WORK_DIR}" "${SRC_DIR}" "${ROOTFS_DIR}" "${MNT_DIR}" "${STATE_DIR}"
cd "${WORK_DIR}"

exec > >(stdbuf -oL -eL tee -a "${LOG_FILE}") 2>&1

on_error() {
    local exit_code=$?
    local line_no=$1
    local cmd="$2"
    {
        echo "=================================================="
        echo "BUILD FAILED AT LINE: ${line_no}"
        echo "EXIT CODE: ${exit_code}"
        echo "FAILED COMMAND: ${cmd}"
        echo "=================================================="
    } | tee "${ERR_FILE}" >&2
    umount -R -l "${MNT_DIR}" 2>/dev/null || true
    umount -R -l "${ROOTFS_DIR}/proc" "${ROOTFS_DIR}/sys" "${ROOTFS_DIR}/dev" 2>/dev/null || true
    losetup -D 2>/dev/null || true
    exit "${exit_code}"
}
trap 'on_error ${LINENO} "${BASH_COMMAND}"' ERR

echo "[1/7] Installing Host Dependencies (Arch Linux Host)..."
if [ ! -f "${STATE_DIR}/01_deps.done" ]; then
    pacman -Syu --needed --noconfirm base-devel git gcc aarch64-linux-gnu-gcc bison flex lz4 openssl ncurses bc dtc uboot-tools arch-install-scripts qemu-user-static binfmt-support gdisk parted dosfstools e2fsprogs rsync wget curl ca-certificates cpio kmod zstd python python-pyelftools swig
    touch "${STATE_DIR}/01_deps.done"
else
    echo "[SKIP] Host dependencies already installed."
fi

echo "[2/7] Cloning Kernel, Firmware, U-Boot & RKBIN Sources..."
if [ ! -f "${STATE_DIR}/02_clone.done" ]; then
    cd "${SRC_DIR}"
    [ -d "linux-orangepi" ] || git clone --depth=1 -b orange-pi-6.1-rk35xx https://github.com/orangepi-xunlong/linux-orangepi.git
    [ -d "orangepi-firmware" ] || git clone --depth=1 https://github.com/orangepi-xunlong/firmware.git
    [ -d "u-boot-orangepi" ] || git clone --depth=1 -b v2017.09-rk3588 https://github.com/orangepi-xunlong/u-boot-orangepi.git
    [ -d "rkbin" ] || git clone --depth=1 https://github.com/rockchip-linux/rkbin.git
    touch "${STATE_DIR}/02_clone.done"
else
    echo "[SKIP] Sources already cloned."
fi

echo "[3/7] Configuring & Compiling Orange Pi 5 Plus Linux Kernel (6.1)..."
if [ ! -f "${STATE_DIR}/03_compile.done" ]; then
    cd "${SRC_DIR}/linux-orangepi"
    make ARCH=arm64 rockchip_linux_defconfig

    ENABLE_OPTS=(
        CONFIG_ROCKCHIP_RKNPU CONFIG_ROCKCHIP_RKNPU_DRM_GEM
        CONFIG_VIDEO_ROCKCHIP_MPP CONFIG_VIDEO_ROCKCHIP_VPU CONFIG_VIDEO_ROCKCHIP_RGA
        CONFIG_DRM_ROCKCHIP CONFIG_ROCKCHIP_DW_HDMI CONFIG_ROCKCHIP_DW_MIPI_DSI
        CONFIG_DRM_PANFROST CONFIG_MALI_MIDGARD CONFIG_MALI_BIFROST
        CONFIG_VIDEO_ROCKCHIP_HDMIRX
        CONFIG_USB_XHCI_HCD CONFIG_USB_XHCI_PLATFORM CONFIG_USB_DWC3 CONFIG_USB_DWC3_OF_SIMPLE
        CONFIG_TYPEC CONFIG_TYPEC_TCPM CONFIG_TYPEC_FUSB302
        CONFIG_R8169 CONFIG_STMMAC_ETH CONFIG_PCIE_ROCKCHIP_DW_HOST CONFIG_NVME_CORE CONFIG_BLK_DEV_NVME
        CONFIG_MMC_DW CONFIG_MMC_DW_ROCKCHIP CONFIG_MMC_SDHCI CONFIG_MMC_SDHCI_OF_ARASAN
        CONFIG_LEDS_TRIGGER_TIMER CONFIG_LEDS_TRIGGER_HEARTBEAT CONFIG_SND_SOC_ROCKCHIP_I2S
        CONFIG_SND_SOC_ROCKCHIP_HDMI CONFIG_SND_SOC_ES8388 CONFIG_SND_SOC_RT5616
        CONFIG_BT_BCM43438 CONFIG_BT_HCIBCM43 ANS_RFKILL CONFIG_CFG80211 CONFIG_MAC80211
    )
    for opt in "${ENABLE_OPTS[@]}"; do
        ./scripts/config --enable "${opt}"
    done

    sed -i -E 's/^# (CONFIG_[A-Z0-9_]+) is not set$/\1=m/' .config

    DISABLE_OPTS=(CONFIG_DRM_NOUVEAU CONFIG_ROCKCHIP_MINIDUMP CONFIG_MALI_KUTF CONFIG_DMABUF_HEAPS_SRAM CONFIG_STMMAC_UIO)
    for opt in "${DISABLE_OPTS[@]}"; do
        ./scripts/config --disable "${opt}" || true
    done

    make olddefconfig

    sed -i '/CONFIG_TOUCHSCREEN_GT9XX/s/^/# /g' drivers/input/touchscreen/Makefile || true
    sed -i '/rk630/s/^/# /g' drivers/mfd/Makefile || true

    make -j"$(nproc)" ARCH=arm64 KCFLAGS="-Wno-error" Image modules dtbs
    KVER=$(make -s kernelrelease)
    echo "${KVER}" > "${STATE_DIR}/kernel_version.txt"
    touch "${STATE_DIR}/03_compile.done"
else
    echo "[SKIP] Kernel already compiled."
    cd "${SRC_DIR}/linux-orangepi"
    KVER=$(make -s kernelrelease)
fi

echo "[4/7] Compiling Official U-Boot Bootloader..."
if [ ! -f "${STATE_DIR}/04_uboot.done" ]; then
    cd "${SRC_DIR}/u-boot-orangepi"
    make distclean
    make orangepi_5_plus_defconfig
    export BL31="${SRC_DIR}/rkbin/bin/rk35/rk3588_bl31_v1.38.elf"
    export ROCKCHIP_TPL="${SRC_DIR}/rkbin/bin/rk35/rk3588_ddr_lp4_2116MHz_lp5_2400MHz_v1.16.bin"
    make -j"$(nproc)" ARCH=arm64
    touch "${STATE_DIR}/04_uboot.done"
else
    echo "[SKIP] U-Boot already compiled."
fi

echo "[5/7] Building Arch Linux ARM RootFS with GNOME & AUR (yay)..."
if [ ! -f "${STATE_DIR}/05_rootfs.done" ]; then
    rm -rf "${ROOTFS_DIR:?}/"*
    mkdir -p "${ROOTFS_DIR}"
    
    cd "${WORK_DIR}"
    if [ ! -f "ArchLinuxARM-aarch64-latest.tar.gz" ]; then
        wget "${ARCH_MIRROR}" -O ArchLinuxARM-aarch64-latest.tar.gz
    fi
    tar -xzf ArchLinuxARM-aarch64-latest.tar.gz -C "${ROOTFS_DIR}"

    cp /usr/bin/qemu-aarch64-static "${ROOTFS_DIR}/usr/bin/"

    mount -t proc /proc "${ROOTFS_DIR}/proc"
    mount --rbind /sys "${ROOTFS_DIR}/sys"
    mount --rbind /dev "${ROOTFS_DIR}/dev"

    echo "arch-opi5plus" > "${ROOTFS_DIR}/etc/hostname"
    
    #Configure mirrors and install packages inside chroot
    chroot "${ROOTFS_DIR}" /bin/bash -c "
        pacman-key --init
        pacman-key --populate archlinuxarm
        pacman -Syu --noconfirm --needed base base-devel git gnome gdm networkmanager wpa_supplicant wireless_tools htop nano curl wget net-tools pciutils usbutils sudo zstd
        systemctl enable gdm NetworkManager

        
        # Create cloner user and configure passwords
        useradd -m -G wheel -s /bin/bash cloner
        echo 'root:farzad' | chpasswd
        echo 'cloner:farzad' | chpasswd
        echo '%wheel ALL=(ALL:ALL) NOPASSWD: ALL' > /etc/sudoers.d/wheel

        # # Install yay to access the AUR as the cloner user
        su - cloner -c 'git clone https://aur.archlinux.org/yay-bin.git /tmp/yay-bin && cd /tmp/yay-bin && makepkg -si --noconfirm'
        
        sed -i 's/#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
        locale-gen
    "

    cd "${SRC_DIR}/linux-orangepi"
    make INSTALL_MOD_PATH="${ROOTFS_DIR}" modules_install
    cp -rf "${SRC_DIR}/orangepi-firmware/firmware/"* "${ROOTFS_DIR}/lib/firmware/" 2>/dev/null || true

    umount -R -l "${ROOTFS_DIR}/proc" "${ROOTFS_DIR}/sys" "${ROOTFS_DIR}/dev" 2>/dev/null || true
    touch "${STATE_DIR}/05_rootfs.done"
else
    echo "[SKIP] Arch RootFS already built."
fi

echo "[6/7] Creating 7GB U-Boot Image for Arch Linux..."
cd "${WORK_DIR}"
KVER=$(cat "${STATE_DIR}/kernel_version.txt")
rm -f "${IMG_RAW}"
truncate -s 7G "${IMG_RAW}"

sgdisk --zap-all "${IMG_RAW}"
sgdisk -n 1:32768:+512M   -t 1:EF00 -c 1:"EFI"       "${IMG_RAW}"
sgdisk -n 2:0:+1024M      -t 2:8300 -c 2:"BOOT"      "${IMG_RAW}"
sgdisk -n 3:0:+4608M      -t 3:8300 -c 3:"ARCH_ROOT" "${IMG_RAW}"
sgdisk -n 4:0:0           -t 4:8200 -c 4:"ARCH_SWAP" "${IMG_RAW}"

dd if="${SRC_DIR}/u-boot-orangepi/idbloader.img" of="${IMG_RAW}" seek=64 conv=notrunc status=progress
dd if="${SRC_DIR}/u-boot-orangepi/u-boot.itb" of="${IMG_RAW}" seek=16384 conv=notrunc status=progress

LOOP=$(losetup -fP --show "${IMG_RAW}")
mkfs.vfat -F 32 -n "EFI" "${LOOP}p1"
mkfs.ext4 -F -L "BOOT" "${LOOP}p2"
mkfs.ext4 -F -L "ARCH_ROOT" "${LOOP}p3"
mkswap -L "ARCH_SWAP" "${LOOP}p4"

mkdir -p "${MNT_DIR}"
mount "${LOOP}p3" "${MNT_DIR}"
mkdir -p "${MNT_DIR}/boot"
mount "${LOOP}p2" "${MNT_DIR}/boot"
mkdir -p "${MNT_DIR}/boot/efi"
mount "${LOOP}p1" "${MNT_DIR}/boot/efi"

echo "Syncing Arch RootFS into p3..."
rsync -aHAX --info=progress2 "${ROOTFS_DIR}/" "${MNT_DIR}/"

cd "${SRC_DIR}/linux-orangepi"
cp arch/arm64/boot/Image "${MNT_DIR}/boot/vmlinuz-${KVER}"
cp .config "${MNT_DIR}/boot/config-${KVER}"
cp System.map "${MNT_DIR}/boot/System.map-${KVER}"
mkdir -p "${MNT_DIR}/boot/dtbs/${KVER}/rockchip"
cp -rf arch/arm64/boot/dts/rockchip/*.dtb "${MNT_DIR}/boot/dtbs/${KVER}/rockchip/"
cp -f arch/arm64/boot/dts/rockchip/rk3588-orangepi-5-plus.dtb "${MNT_DIR}/boot/dtbs/${KVER}/rockchip/"

UUID_ROOT=$(blkid -s UUID -o value "${LOOP}p3")
UUID_BOOT=$(blkid -s UUID -o value "${LOOP}p2")
UUID_EFI=$(blkid -s UUID -o value "${LOOP}p1")
UUID_SWAP=$(blkid -s UUID -o value "${LOOP}p4")

mkdir -p "${MNT_DIR}/boot/extlinux"
cat <<EOF > "${MNT_DIR}/boot/extlinux/extlinux.conf"
timeout 30
default ArchLinux-OPI5Plus-6.1

label ArchLinux-OPI5Plus-6.1
    kernel /vmlinuz-${KVER}
    initrd /initrd.img-${KVER}
    fdt /dtbs/${KVER}/rockchip/rk3588-orangepi-5-plus.dtb
    append root=UUID=${UUID_ROOT} rw rootwait console=ttyS2,1500000 console=tty1 video=HDMI-A-1:1920x1080@60 cgroup_enable=cpuset cgroup_memory=1 cgroup_enable=memory swapaccount=1
EOF

cat <<EOF > "${MNT_DIR}/etc/fstab"
UUID=${UUID_ROOT}   /           ext4    defaults,noatime,errors=remount-ro  0   1
UUID=${UUID_BOOT}   /boot       ext4    defaults,noatime                    0   2
UUID=${UUID_EFI}    /boot/efi   vfat    umask=0077                          0   1
UUID=${UUID_SWAP}   none        swap    sw                                  0   0
EOF

sync
umount -R -l "${MNT_DIR}"
losetup -d "${LOOP}"

echo "[7/7] Compressing Final Image with ZSTD..."
cd "${WORK_DIR}"
rm -f "${IMG_ZST}"
zstd -T0 -6 --sparse "${IMG_RAW}" -o "${IMG_ZST}"
rm -f "${IMG_RAW}"

echo "=================================================="
echo "SUCCESS! Arch Linux ARM U-Boot Image Ready:"
echo "Image: ${IMG_ZST}"
echo "User: root & cloner | Password: farzad"
echo "AUR helper (yay) is pre-configured for cloner user."
echo "=================================================="
