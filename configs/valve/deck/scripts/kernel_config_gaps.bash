#!/bin/bash
# List options Valve's kernel config enables that the valve/deck build loses.
#
# valve/deck builds from Valve's config.x86_64 and config-neptune, then applies
# every layer's fragments and kernel/05-trim. A fragment can still drop a Deck
# driver: it may disable a dependency, or a new kernel series may rename a
# symbol the trim keeps by name, and Kconfig drops the dependent options
# without an error. (In 7.x, I2C_DESIGNWARE_CORE became a visible option and
# the Deck lost its speakers.) Run after building a new kernel, and add the
# options the Deck needs to kernel/04-keep. Most lines name drivers for
# hardware the trim removed on purpose.
#
# The second list names every option Valve enables that a SkiffOS fragment
# disables, outside kernel/05-trim and Valve's own 02-neptune. Review each one:
# configs-base disables CONFIG_OVERLAY_FS_METACOPY, and the Deck then refused
# the metacopy entries in its persistent overlays and lost its Wi-Fi profiles.
# Re-enable the ones the Deck needs in kernel/03-fixes.
#
# Usage, from the SkiffOS root, after update_neptune.bash and a build:
#
#   ./configs/valve/deck/scripts/kernel_config_gaps.bash [pattern]
#
# pattern is an extended regex over option names, without the CONFIG_ prefix
# (default: the I2C, sound, HID, IIO, extcon and AMD pin/SPI drivers).
set -eo pipefail

PATTERN=${1:-'(I2C|SND_SOC|HID|IIO|EXTCON|PINCTRL_AMD|SPI_AMD)[A-Z0-9_]*'}
SKIFF_WORKSPACE=${SKIFF_WORKSPACE:-deck}
WORK=${NEPTUNE_WORK:-./workspaces/.neptune}
BUILT=./workspaces/${SKIFF_WORKSPACE}/build/linux-custom/.config
MERGED=./workspaces/.config_${SKIFF_WORKSPACE}/kernel/config
DECK=./configs/valve/deck/kernel

valve=$(find "${WORK}" -maxdepth 2 -path '*/linux-neptune-*/config.x86_64' | sort -V | tail -n1)
if [ -z "${valve}" ] || [ ! -f "${BUILT}" ] || [ ! -f "${MERGED}" ]; then
	echo "need ${WORK}/linux-neptune-*/config.x86_64 (run update_neptune.bash) and ${BUILT} (build the kernel)" >&2
	exit 1
fi

echo "# Enabled by Valve for Deck hardware, missing from the build:"
cat "${valve}" "${DECK}/02-neptune" |
	grep -E "^CONFIG_${PATTERN}=[ym]$" |
	sort -u |
	while IFS='=' read -r k v; do
		grep -q "^${k}=" "${BUILT}" || echo "${k}=${v}"
	done

# Option names a fragment disables, one per line.
disabled() {
	sed -nE 's/^# (CONFIG_[A-Z0-9_]+) is not set$/\1/p; s/^(CONFIG_[A-Z0-9_]+)=n$/\1/p' "$@" | sort -u
}

echo "# Enabled by Valve, disabled by a SkiffOS fragment:"
comm -12 \
	<(cat "${valve}" "${DECK}/02-neptune" | sed -nE 's/^(CONFIG_[A-Z0-9_]+)=[ym]$/\1/p' | sort -u) \
	<(comm -23 <(disabled "${MERGED}") <(disabled "${DECK}/02-neptune" "${DECK}/05-trim"))
