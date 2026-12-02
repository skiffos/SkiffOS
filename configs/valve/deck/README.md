# SkiffOS on Steam Deck

![Screenshot](../../../resources/images/valve-deck-screenshot.png)

The configuration package **valve/deck** is for the **Steam Deck** by Valve.

It is recommended to also use the **core/steam** layer to add SteamOS in a container.

Reference:

 - https://en.wikipedia.org/wiki/Steam_Deck
 - https://help.steampowered.com/en/faqs/view/69E3-14AF-9764-4C28
 - https://github.com/mikeroyal/Steam-Deck-Guide
 - https://steamdeck-packages.steamos.cloud/archlinux-mirror/sources/jupiter-main/

## Getting Started

Set the comma-separated `SKIFF_CONFIG` variable:

```sh
$ export SKIFF_CONFIG=valve/deck,core/steam
$ make configure                   # configure the system
$ make compile                     # build the system
```

Once the build is complete, we will flash to a MicroSD card to boot. You will
need to `sudo bash` for this on most systems.

```sh
$ sudo bash             # switch to root
$ export INTEL_DESKTOP_DISK=/dev/sdz # make sure this is right! (usually sdb)
$ make cmd/intel/desktop/format  # tell skiff to format the device
$ make cmd/intel/desktop/install # tell skiff to install the os
```

You only need to run the `format` step once. It will create the partition table.
The `install` step will overwrite the current Skiff installation on the card,
taking care to not touch any persistent data (from the persist partition). It's
safe to upgrade Skiff independently from your persistent data.

## Updating the Kernel and Firmware

Valve publishes the Deck kernel (`linux-neptune-*`) and firmware
(`linux-firmware-neptune-*`) only as Arch source packages in the SteamOS
package mirror. Each `src.tar.gz` holds a bare Git repository and the PKGBUILD
naming the tag it builds. Buildroot fetches pinned GitHub tarballs, so the
tags are mirrored into [skiffos/linux] (branch `valve-<major>.<minor>.x`) and
[skiffos/linux-firmware-neptune].

[skiffos/linux]: https://github.com/skiffos/linux
[skiffos/linux-firmware-neptune]: https://github.com/skiffos/linux-firmware-neptune

`scripts/update_neptune.bash` does the whole bump. From the SkiffOS root:

```sh
$ ./configs/valve/deck/scripts/update_neptune.bash             # jupiter-main
$ ./configs/valve/deck/scripts/update_neptune.bash jupiter-3.10 # a stable channel
```

It picks the newest kernel and firmware in the channel, pushes each tag to its
mirror, and rewrites:

 - `buildroot/kernel`: the kernel tarball location
 - `resources/linux-neptune.config`: Valve's `config.x86_64`, the base config
 - `kernel/02-neptune`: Valve's `config-neptune` fragment, verbatim
 - `buildroot_ext/package/linux-firmware-neptune`: version, commit and hashes
 - the board table in the top-level `README.md`

Pushing needs write access to both mirrors. `NEPTUNE_LINUX_KEY` and
`NEPTUNE_FIRMWARE_KEY` name per-repository deploy keys (default
`~/.ssh/id_skiffos_linux` and `~/.ssh/id_skiffos_linux_firmware_neptune`);
without them the script uses your normal SSH config. `NEPTUNE_PUSH=0` rewrites
the config without pushing, for re-running after the tags are already on
GitHub.

The script exits non-zero if a path the firmware package installs is missing
from the new tag. Valve occasionally moves files (the CS35L41 amplifier
firmware moved under `cirrus/` in 2026); edit the `DIRS`/`FILES` lists in
`linux-firmware-neptune.mk` and run it again. Review the `02-neptune` diff for
options that conflict with `03-fixes`, then regenerate the trim (see below) and
rebuild:

```sh
$ SKIFF_WORKSPACE=deck make configure br/linux-source
$ ./configs/valve/deck/scripts/trim_kernel_config.bash
$ SKIFF_WORKSPACE=deck make configure compile
```

A new kernel series can rename or add a Kconfig symbol that a fragment depends
on, and the merge drops the dependent options silently (Linux 6.13 made
`I2C_DESIGNWARE_CORE` a visible option, which cost the Deck its speakers). After
the build, list the Deck-relevant options Valve enables that the built kernel
lacks, and add the ones the Deck needs to `kernel/04-keep`:

```sh
$ ./configs/valve/deck/scripts/kernel_config_gaps.bash
```

Its second list names the options Valve enables that another layer's fragment
disables. Re-enable the ones the Deck needs in `kernel/03-fixes`. SkiffOS's
base disables `OVERLAY_FS_METACOPY`, for example, but the persistent overlays,
such as the NetworkManager connections under `/mnt/persist/skiff`, hold
metacopy entries, and a kernel without it refuses them and loses the Wi-Fi
profiles.

### Kernel Config

The kernel builds from Valve's `config.x86_64`, with these fragments applied in
order after the other layers' fragments:

 - `kernel/02-neptune`: Valve's Deck options
 - `kernel/03-fixes`: built-in eMMC drivers, unsigned and uncompressed modules,
   overlay metacopy
 - `kernel/04-keep`: external controllers, and the OLED model's drivers
 - `kernel/05-trim`: generated, disables modules for hardware a Deck lacks

`scripts/trim_kernel_config.bash` writes `05-trim`. It removes a module only
when every device alias the module declares is on a fixed bus (PCI, ACPI,
platform, I2C, SPI, DMI, CPU and the like) and no device a captured Deck reports
matches it. A module without aliases goes with its driver when it sits in that
driver's directory, as iwlmvm does under iwlwifi, or when every module using it
is trimmed, as mdev is under kvmgt. USB, HID, Bluetooth and SD drivers stay, as
do file systems, netfilter, crypto and the other modules without a device alias
that something kept may load. Layers after `valve/deck` can enable a trimmed
option again; the script lists those.

`hardware/modules` and `hardware/modalias` list the loaded modules and device
aliases of each captured Deck. Capture another model, then regenerate the trim:

```sh
$ ./configs/valve/deck/scripts/trim_kernel_config.bash capture root@deck 1940
$ ./configs/valve/deck/scripts/trim_kernel_config.bash
```

To build a driver the trim removes, add its option to `kernel/04-keep` and run
the script again.

## Updating Over SSH

A Deck running SkiffOS from the NVMe can be updated in place without an SD
card. `scripts/push_intel_desktop.bash` copies the new kernel, squashfs and
`skiff-init` into `/mnt/persist/boot` next to the installed ones:

```sh
$ SKIFF_WORKSPACE=deck ./scripts/push_intel_desktop.bash root@my-deck:22
$ ssh root@my-deck reboot
```

After the reboot, check `uname -r`, `/etc/skiff-release`, and that
`/proc/asound/cards` lists `acp5x` (the internal speakers and headphone jack).

Each release is installed as `bzImage-skiffos-<release>` and
`init-skiffos-<release>.squashfs`. rEFInd boots the newest kernel and lists the
older ones, so if the new release does not come up, power on while watching the
rEFInd menu (hold the power button to force off first) and select the previous
kernel. Files are copied under temporary names and renamed into place, kernel
last, so an interrupted copy leaves the previous release as the default.

Delete old `bzImage-skiffos-*` / `init-skiffos-*.squashfs` pairs once the new
one is known good; the script refuses to copy if `/mnt/persist/boot` lacks room.

## Boot Process

To access the boot menu, power on the device while holding volume-down.

Use the d-pad to select "Boot menu."

Select the "EFI SD Card" to boot from the MicroSD.

## Startup

You can connect to the deck via SSH, see the SkiffOS readme for more info.

## Overwriting SteamOS on NVME Drive

NOTE: these instructions may cause issues, proceed at your own risk!

You can install SkiffOS on the NVME drive once you have booted to the SD card.

 1. Boot SkiffOS on the SD card and ssh in.
 2. Enter the parted prompt with `parted /dev/nvme0n1`
 3. Wipe the drive with `mklabel gpt`.
 4. `mkpart primary fat32 1049kB 538MB`
 5. `name 1 EFI`
 6. `set 1 boot on`
 7. `mkpart primary ext4 538MB "100%"`
 8. `name 2 SKIFFOS`
 9. Type `quit` and press enter to exit parted.
 10. `partprobe /dev/nvme0n1`
 11. `mkfs.vfat -n EFI -F 32 /dev/nvme0n1p1`
 12. `mkfs.ext4 -F -L "SKIFFOS" /dev/nvme0n1p2`
 13. `mkdir -p /mnt/nvme/efi /mnt/nvme/persist /mnt/efi`
 14. `mount /dev/mmcblk0p1 /mnt/efi`
 15. `mount /dev/nvme0n1p1 /mnt/nvme/efi`
 16. `mount /dev/nvme0n1p2 /mnt/nvme/persist`
 17. `rsync -rav /mnt/efi/ /mnt/nvme/efi/`
 18. `rsync -rav /mnt/persist/boot/ /mnt/nvme/persist/boot/`
 19. Edit /mnt/nvme/persist/boot/refind_linux.conf and change `root=PARTUUID=...` to `root=/dev/nvme0n1p2`
 20. `sync`
 21. `reboot`

After rebooting, the system will reboot into SkiffOS from the NVME drive.

### Formatting the SD card

You can format the SD card as storage after connecting to your Deck:

1. Boot SkiffOS on the Steam Deck with the SD card removed.
2. SSH to the deck.
3. Insert the SD card.
4. Enter the parted prompt with `parted /dev/mmcblk0`
5. Wipe the SD card with `mklabel gpt`
6. `mkpart primary ext4 0% 100%`
7. `name 1 STORAGE`
8. Type `quit` and press enter to exit parted.
9. `partprobe /dev/mmcblk0`
10. `mkfs.ext4 -F -L "STORAGE" /dev/mmcblk0p1`

The MicroSD card can then be mounted: `mkdir -p /mnt/sd && mount /dev/mmcblk0p1 /mnt/sd`
