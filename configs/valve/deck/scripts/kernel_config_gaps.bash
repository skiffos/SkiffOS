#!/bin/bash
# List options Valve's kernel config enables for Deck hardware that the built
# valve/deck kernel config lacks.
#
# Valve builds linux-neptune from Arch's config.x86_64 merged with
# config-neptune. SkiffOS builds from x86_64_defconfig and its layers' fragments,
# so a new kernel series can rename or add a symbol that a fragment depends on,
# and the merge drops the dependent options without an error. (In 7.x,
# I2C_DESIGNWARE_CORE became a visible option and the Deck lost its speakers.)
# Run after building a new kernel, and add the options the Deck needs to
# kernel/01-base. Most lines name drivers for other hardware.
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

valve=$(find "${WORK}" -maxdepth 2 -path '*/linux-neptune-*/config.x86_64' | sort -V | tail -n1)
if [ -z "${valve}" ] || [ ! -f "${BUILT}" ]; then
	echo "need ${WORK}/linux-neptune-*/config.x86_64 (run update_neptune.bash) and ${BUILT} (build the kernel)" >&2
	exit 1
fi

cat "${valve}" ./configs/valve/deck/kernel/02-neptune |
	grep -E "^CONFIG_${PATTERN}=[ym]$" |
	sort -u |
	while IFS='=' read -r k v; do
		grep -q "^${k}=" "${BUILT}" || echo "${k}=${v}"
	done
