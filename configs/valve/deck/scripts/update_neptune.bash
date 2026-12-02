#!/bin/bash
# Update valve/deck to the newest Steam Deck kernel and firmware that Valve
# publishes in a SteamOS package channel.
#
# Valve publishes linux-neptune and linux-firmware-neptune only as Arch source
# packages: each src.tar.gz holds a bare Git repository and a PKGBUILD naming
# the tag it builds. Buildroot fetches a pinned GitHub tarball, so this script
# mirrors each tag into skiffos/linux (branch valve-<major>.<minor>.x) and
# skiffos/linux-firmware-neptune, then rewrites the config to pin the commits:
#
#   buildroot/kernel                 kernel tarball location
#   resources/linux-neptune.config   Valve's config.x86_64, the base config
#   kernel/02-neptune                Valve's config-neptune fragment, verbatim
#   linux-firmware-neptune           version, commit and hashes
#   README.md (repo root)            board table kernel version
#
# Run trim_kernel_config.bash afterwards to regenerate kernel/05-trim.
#
# Usage, from the SkiffOS root:
#
#   ./configs/valve/deck/scripts/update_neptune.bash [channel]
#
# channel defaults to jupiter-main. Environment:
#
#   NEPTUNE_WORK         download and extract directory (default ./workspaces/.neptune)
#   NEPTUNE_PUSH=0       rewrite the config without pushing (the commits must
#                        already be on GitHub for the build to fetch them)
#   NEPTUNE_LINUX_KEY    SSH key that can push skiffos/linux
#                        (default ~/.ssh/id_skiffos_linux)
#   NEPTUNE_FIRMWARE_KEY SSH key that can push skiffos/linux-firmware-neptune
#                        (default ~/.ssh/id_skiffos_linux_firmware_neptune)
#
# A missing key falls back to the user's normal SSH configuration.
set -eo pipefail

CHANNEL=${1:-jupiter-main}
MIRROR=https://steamdeck-packages.steamos.cloud/archlinux-mirror/sources/${CHANNEL}

if [ ! -d ./configs/valve/deck ]; then
	echo "run from the SkiffOS root: ./configs/valve/deck/scripts/update_neptune.bash" >&2
	exit 1
fi
SKIFF_ROOT=$(pwd)
DECK=${SKIFF_ROOT}/configs/valve/deck
FW_PKG=${DECK}/buildroot_ext/package/linux-firmware-neptune
WORK=${NEPTUNE_WORK:-${SKIFF_ROOT}/workspaces/.neptune}
mkdir -p "${WORK}"

# newest_source prints the source package in the channel with the highest
# version, where $1 matches the whole file name and its first group the version.
newest_source() {
	curl -fsSL "${MIRROR}/" |
		grep -oE "href=\"[^\"]+\"" |
		sed -E 's/^href="(.*)"$/\1/' |
		sed -n -E "s/^($1)\$/\2 \1/p" |
		sort -V |
		tail -n1 |
		cut -d' ' -f2
}

# fetch_source downloads and extracts a source package, printing its directory.
fetch_source() {
	local name=$1
	if [ ! -f "${WORK}/${name}" ]; then
		curl -fL --retry 3 -o "${WORK}/${name}.partial" "${MIRROR}/${name}" >&2
		mv "${WORK}/${name}.partial" "${WORK}/${name}"
	fi
	local dir
	dir=$(tar tzf "${WORK}/${name}" | head -n1 | cut -d/ -f1)
	rm -rf "${WORK:?}/${dir}"
	tar xzf "${WORK}/${name}" -C "${WORK}"
	echo "${WORK}/${dir}"
}

# pkgbuild_var reads a plain assignment from a PKGBUILD.
pkgbuild_var() {
	sed -n -E "s/^$2=['\"]?([^'\"]*)['\"]?\$/\1/p" "$1/PKGBUILD" | head -n1
}

# push_tag mirrors a tag, and optionally a branch at the tag, to a GitHub repo.
push_tag() {
	local gitdir=$1 repo=$2 key=$3 tag=$4 branch=$5
	if [ "${NEPTUNE_PUSH:-1}" = "0" ]; then
		echo "NEPTUNE_PUSH=0: not pushing ${tag} to ${repo}"
		return
	fi
	local refs=("refs/tags/${tag}")
	if [ -n "${branch}" ]; then
		refs+=("${tag}^{commit}:refs/heads/${branch}")
	fi
	if [ -f "${key}" ]; then
		GIT_SSH_COMMAND="ssh -F /dev/null -o IdentitiesOnly=yes -i ${key}" \
			git -C "${gitdir}" push "git@github.com:${repo}.git" "${refs[@]}"
	else
		git -C "${gitdir}" push "git@github.com:${repo}.git" "${refs[@]}"
	fi
}

# mk_list prints each word appended to the make variables matching $2 in $1.
mk_list() {
	awk -v re="^($2) [+]=" '
		$0 ~ re { inb = 1; sub(/^[^=]*[+]=/, "") }
		inb {
			cont = ($0 ~ /\\[ \t]*$/)
			gsub(/\\/, "")
			for (i = 1; i <= NF; i++) print $i
			if (!cont) inb = 0
		}' "$1"
}

# github_sha256 hashes the tarball Buildroot's github helper downloads.
github_sha256() {
	curl -fsSL --retry 3 "https://github.com/$1/archive/$2/$3" | sha256sum | cut -d' ' -f1
}

kernel_src=$(newest_source 'linux-neptune-[0-9]+-([0-9][^-]*-[0-9]+)\.src\.tar\.gz')
firmware_src=$(newest_source 'linux-firmware-neptune-jupiter\.([0-9]{8}\.[0-9]+-[0-9]+)\.src\.tar\.gz')
if [ -z "${kernel_src}" ] || [ -z "${firmware_src}" ]; then
	echo "no linux-neptune or linux-firmware-neptune source in ${MIRROR}" >&2
	exit 1
fi
echo "kernel:   ${kernel_src}"
echo "firmware: ${firmware_src}"

# Kernel.
kdir=$(fetch_source "${kernel_src}")
ktag=$(pkgbuild_var "${kdir}" _tag)
kpkgrel=$(pkgbuild_var "${kdir}" pkgrel)
kgit=${kdir}/$(pkgbuild_var "${kdir}" _srcname)
kcommit=$(git -C "${kgit}" rev-parse "${ktag}^{commit}")
kseries=$(echo "${ktag}" | cut -d. -f1-2)
echo "kernel tag ${ktag} commit ${kcommit}"
push_tag "${kgit}" skiffos/linux "${NEPTUNE_LINUX_KEY:-${HOME}/.ssh/id_skiffos_linux}" \
	"${ktag}" "valve-${kseries}.x"

cat >"${DECK}/buildroot/kernel" <<EOF
BR2_LINUX_KERNEL=y
BR2_LINUX_KERNEL_CUSTOM_TARBALL=y
BR2_KERNEL_HEADERS_AS_KERNEL=y
# BR2_LINUX_KERNEL_USE_ARCH_DEFAULT_CONFIG is not set
BR2_LINUX_KERNEL_USE_CUSTOM_CONFIG=y
BR2_LINUX_KERNEL_CUSTOM_CONFIG_FILE="SKIFF_CONFIG_ROOT/resources/linux-neptune.config"

# Steam ${CHANNEL} channel as of $(date +%Y-%m-%d), mirrored to skiffos/linux
# by scripts/update_neptune.bash.
# ${MIRROR}/${kernel_src}
# tag ${ktag}
BR2_LINUX_KERNEL_CUSTOM_TARBALL_LOCATION="\$(call github,skiffos,linux,${kcommit})/linux-valve-${ktag}-${kpkgrel}.tar.gz"
EOF
cp "${kdir}/config.x86_64" "${DECK}/resources/linux-neptune.config"
cp "${kdir}/config-neptune" "${DECK}/kernel/02-neptune"
sed -i -E "s/(\| \[valve\/deck\] +\| N\/A +\| ✔ )valve-[^ ]+/\1valve-${ktag%%-valve*}/" "${SKIFF_ROOT}/README.md"

# Firmware.
fdir=$(fetch_source "${firmware_src}")
ftag=$(pkgbuild_var "${fdir}" _tag)
fgit=${fdir}/linux-firmware-neptune
fcommit=$(git -C "${fgit}" rev-parse "${ftag}^{commit}")
fversion=${ftag#jupiter-}
echo "firmware tag ${ftag} commit ${fcommit}"
push_tag "${fgit}" skiffos/linux-firmware-neptune \
	"${NEPTUNE_FIRMWARE_KEY:-${HOME}/.ssh/id_skiffos_linux_firmware_neptune}" "${ftag}" ""

fmk=${FW_PKG}/linux-firmware-neptune.mk
sed -i -E \
	-e "s|^# linux-firmware-neptune-.*\.src\.tar\.gz$|# ${firmware_src}|" \
	-e "s|^LINUX_FIRMWARE_NEPTUNE_VERSION = .*|LINUX_FIRMWARE_NEPTUNE_VERSION = ${fversion}|" \
	-e "s|^LINUX_FIRMWARE_NEPTUNE_SITE = .*|LINUX_FIRMWARE_NEPTUNE_SITE = \$(call github,skiffos,linux-firmware-neptune,${fcommit})|" \
	"${fmk}"

# Every license file the package lists, plus WHENCE, hashed from the tag.
licenses=$(mk_list "${fmk}" LINUX_FIRMWARE_NEPTUNE_ALL_LICENSE_FILES | sort -u)
hashes="# Locally calculated"
h=$(github_sha256 skiffos/linux-firmware-neptune "${fcommit}" "linux-firmware-neptune-${fversion}.tar.gz")
hashes+=$'\n'"sha256  ${h}  linux-firmware-neptune-${fversion}.tar.gz"
for f in ${licenses}; do
	h=$(git -C "${fgit}" show "${ftag}:${f}" | sha256sum | cut -d' ' -f1)
	hashes+=$'\n'"sha256  ${h}  ${f}"
done
echo "${hashes}" >"${FW_PKG}/linux-firmware-neptune.hash"

# Every path the package installs must exist in the new tag.
paths=$(mk_list "${fmk}" 'LINUX_FIRMWARE_NEPTUNE_(DIRS|FILES)')
tree=$(git -C "${fgit}" ls-tree -r --name-only "${ftag}")
missing=0
while read -r p; do
	re="^$(echo "${p}" | sed -e 's/\./\\./g' -e 's/\*/[^\/]*/g')(/|$)"
	if ! grep -qE "${re}" <<<"${tree}"; then
		echo "firmware path ${p} is not in ${ftag}; edit ${fmk}" >&2
		missing=1
	fi
done <<<"${paths}"

echo
echo "Updated valve/deck to kernel ${ktag} and firmware ${ftag}."
echo "Review the diff, especially kernel/02-neptune, then run"
echo "trim_kernel_config.bash and rebuild."
exit ${missing}
