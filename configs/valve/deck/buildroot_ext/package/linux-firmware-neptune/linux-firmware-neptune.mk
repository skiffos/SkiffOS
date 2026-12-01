################################################################################
#
# linux-firmware-neptune
#
################################################################################

# https://steamdeck-packages.steamos.cloud/archlinux-mirror/sources/jupiter-main
# linux-firmware-neptune-jupiter.20260910.1-1.src.tar.gz
LINUX_FIRMWARE_NEPTUNE_VERSION = 20260910.1
LINUX_FIRMWARE_NEPTUNE_SITE = $(call github,skiffos,linux-firmware-neptune,9dda50b0fb2ac2ea4f0ec41f21e731c5c8e8ad85)

LINUX_FIRMWARE_NEPTUNE_DEPENDENCIES = linux-firmware

LINUX_FIRMWARE_NEPTUNE_LICENSE = Proprietary
LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES += WHENCE

LINUX_FIRMWARE_NEPTUNE_DIRS += \
	3com \
	amd \
	amd-ucode \
	ath10k \
	ath11k \
	bnx2* \
	brcm \
	qed
LINUX_FIRMWARE_NEPTUNE_FILES += \
	atmel/wilc1000* \
	carl9170* \
	cbfw*

LINUX_FIRMWARE_NEPTUNE_DIRS += amdgpu
LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES += LICENSE.amdgpu

# Speaker amplifier DSP firmware for the Deck's CS35L41 pair.
LINUX_FIRMWARE_NEPTUNE_FILES += cirrus/cs35l41-dsp1-spk-prot.*
LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES += LICENSE.cirrus

LINUX_FIRMWARE_NEPTUNE_FILES += intel/ibt-* intel/ice
LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES += LICENCE.ibt_firmware

LINUX_FIRMWARE_NEPTUNE_FILES += cxgb*
LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES += LICENCE.chelsio_firmware

LINUX_FIRMWARE_NEPTUNE_FILES += iwlwifi-*
LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES += LICENCE.iwlwifi_firmware

LINUX_FIRMWARE_NEPTUNE_DIRS += mediatek
LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES += \
	LICENCE.ralink_a_mediatek_company_firmware

LINUX_FIRMWARE_NEPTUNE_DIRS += qca qcom
LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES += LICENSE.qcom

# Wi-Fi and Bluetooth for the LCD Deck's RTL8822CE.
LINUX_FIRMWARE_NEPTUNE_DIRS += rtw88 rtl_bt rtlwifi
LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES += LICENCE.rtlwifi_firmware.txt

# Some license files may be listed more than once, so we have to remove
# duplicates
LINUX_FIRMWARE_NEPTUNE_LICENSE_FILES = \
	$(sort $(LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES))

define LINUX_FIRMWARE_NEPTUNE_BUILD_CMDS
	mkdir -p $(@D)/kernel/x86/microcode
	cat $(@D)/amd-ucode/microcode_amd*.bin > \
		$(@D)/kernel/x86/microcode/AuthenticAMD.bin

	# Reproducibility: strip the inode and device numbers from the cpio archive
	cd $(@D) && \
		echo kernel/x86/microcode/AuthenticAMD.bin | \
		bsdtar --uid 0 --gid 0 -cnf - -T - | \
		bsdtar --null -cf - --format=newc @- > $(@D)/amd-ucode.img
endef

define LINUX_FIRMWARE_NEPTUNE_INSTALL_TARGET_CMDS
	mkdir -p $(TARGET_DIR)/lib/firmware
	cd $(@D) && \
		$(TAR) cf install.tar $(sort $(LINUX_FIRMWARE_NEPTUNE_FILES) $(LINUX_FIRMWARE_NEPTUNE_DIRS)) && \
		$(TAR) xf install.tar -C $(TARGET_DIR)/lib/firmware
endef

LINUX_FIRMWARE_NEPTUNE_INSTALL_IMAGES = YES
define LINUX_FIRMWARE_NEPTUNE_INSTALL_IMAGES_CMDS
	$(INSTALL) -D -m 0644 $(@D)/amd-ucode.img \
		$(BINARIES_DIR)/boot_part/amd-ucode.img
endef

$(eval $(generic-package))
