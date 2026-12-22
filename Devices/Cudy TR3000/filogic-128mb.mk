# Cudy TR3000 128MB v1：复制自上游 Device/cudy_tr3000-v1-ubootmod。
# 仅设备名、菜单显示型号与 DTS 文件名不同；硬件定义与分区和 ubootmod 完全一致。
# 由 Build.sh 追加到 target/linux/mediatek/image/filogic.mk 末尾。
define Device/cudy_tr3000-128mb-v1
  DEVICE_VENDOR := Cudy
  DEVICE_MODEL := TR3000
  DEVICE_VARIANT := 128MB v1
  DEVICE_DTS := mt7981b-cudy-tr3000-128mb-v1
  DEVICE_DTS_DIR := ../dts
  # DTS 的 compatible 仍为 cudy,tr3000-v1-ubootmod，补上旧设备名保证 sysupgrade 兼容
  SUPPORTED_DEVICES += cudy,tr3000-v1-ubootmod
  # 上游 U-Boot/mt7981_cudy_tr3000-v1 的 BUILD_DEVICES 只挂 cudy_tr3000-v1-ubootmod；
  # 不把本 profile 补进 BUILD_DEVICES，u-boot 包不会按默认选中，BL2/FIP 产物缺失，
  # 构建会在 ARTIFACT/preloader.bin 处 cat 不到 mt7981-cudy-ddr3-bl2.img。
  # 这里显式依赖 U-Boot 与 BL2 包（由 Build.sh 同时补 BUILD_DEVICES）。
  DEVICE_PACKAGES := u-boot-mt7981_cudy_tr3000-v1 trusted-firmware-a-mt7981-cudy-ddr3 \
	kmod-usb3 kmod-mt7915e kmod-mt7981-firmware mt7981-wo-firmware automount
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  KERNEL_IN_UBI := 1
  UBOOTENV_IN_UBI := 1
  IMAGES := sysupgrade.itb
  KERNEL_INITRAMFS_SUFFIX := -recovery.itb
  KERNEL := kernel-bin | gzip
  KERNEL_INITRAMFS := kernel-bin | lzma | \
	fit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | pad-to 64k
  IMAGE/sysupgrade.itb := append-kernel | \
	fit gzip $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb external-static-with-rootfs | append-metadata
  ARTIFACTS := preloader.bin bl31-uboot.fip
  ARTIFACT/preloader.bin := mt7981-bl2 cudy-ddr3
  ARTIFACT/bl31-uboot.fip := mt7981-bl31-uboot cudy_tr3000-v1
endef
TARGET_DEVICES += cudy_tr3000-128mb-v1
