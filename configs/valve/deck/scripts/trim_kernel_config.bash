#!/bin/bash
# Generate kernel/05-trim, which removes the modules for hardware a Steam Deck
# cannot have.
#
# valve/deck builds from Valve's config.x86_64, which enables drivers for most
# x86 hardware, and intel/desktop adds more. A Deck's internal hardware is
# fixed: only its USB-C port, Bluetooth and SD slot gain devices at runtime.
# A module is removed only when every device alias it declares names a fixed
# bus (PCI, ACPI, platform, I2C, SPI, DMI, CPU, HD-audio and the like) and no
# device in the captured Deck inventory matches it. The trim keeps:
#
#   - every module with a USB, HID, SDIO, MDIO, input or other hotplug alias
#   - every module without a device alias: file systems, netfilter, crypto,
#     protocols and virtual network devices
#   - every module listed in hardware/modules or matching hardware/modalias
#   - the dependencies of each kept module, except an alias-less module in a
#     trimmed driver's directory (iwlmvm serves only iwlwifi's hardware)
#   - every option kernel/02-neptune and kernel/04-keep set
#
# Module aliases come from Valve's binary linux-neptune package and from the
# workspace's last build. make localmodconfig maps the kept modules to options.
# Layers after valve/deck may enable a trimmed option again.
#
# Usage, from the SkiffOS root:
#
#   ./configs/valve/deck/scripts/trim_kernel_config.bash capture root@deck|- [port]
#   ./configs/valve/deck/scripts/trim_kernel_config.bash
#
# capture adds a running Deck's loaded modules and device aliases to
# hardware/modules and hardware/modalias; capture each Deck model the image
# should support. With - in place of the host, it reads the listing from stdin,
# for a Deck that only another machine can reach:
#
#   ssh -p 1940 root@deck "$(trim_kernel_config.bash list)" |
#     ssh build-host 'cd skiffos && ./configs/valve/deck/scripts/trim_kernel_config.bash capture -'
#
# The second form rewrites kernel/05-trim. It needs a
# configured workspace (make configure), the kernel tarball (make
# br/linux-source) and the host toolchain (make compile, or a previous build).
# Environment:
#
#   SKIFF_WORKSPACE  workspace (default deck)
#   NEPTUNE_WORK     download and scratch directory (default ./workspaces/.neptune)
set -eo pipefail
export PATH=${PATH}:/usr/sbin:/sbin

# LIST prints a Deck's loaded modules, a --- line, then its device aliases.
LIST='cut -d" " -f1 /proc/modules; echo ---; find /sys/devices -name modalias -exec cat {} + 2>/dev/null'
if [ "$1" = "list" ]; then
	echo "${LIST}"
	exit 0
fi

DECK=./configs/valve/deck
HW=${DECK}/hardware
if [ ! -d "${DECK}" ]; then
	echo "run from the SkiffOS root: ${DECK}/scripts/trim_kernel_config.bash" >&2
	exit 1
fi

if [ "$1" = "capture" ]; then
	host=${2:?usage: trim_kernel_config.bash capture root@deck|- [port]}
	if [ "${host}" = "-" ]; then
		out=$(cat)
	else
		out=$(ssh -p "${3:-22}" "${host}" "${LIST}")
	fi
	if ! grep -qx -- --- <<<"${out}"; then
		echo "capture: the listing lacks its --- separator" >&2
		exit 1
	fi
	mkdir -p "${HW}"
	{ cat "${HW}/modules" 2>/dev/null || true; sed '/^---$/,$d' <<<"${out}"; } |
		tr - _ | sort -u >"${HW}/modules.new"
	{ cat "${HW}/modalias" 2>/dev/null || true; sed '1,/^---$/d' <<<"${out}"; } |
		sed '/^$/d' | sort -u >"${HW}/modalias.new"
	mv "${HW}/modules.new" "${HW}/modules"
	mv "${HW}/modalias.new" "${HW}/modalias"
	echo "${HW}: $(wc -l <"${HW}/modules") modules, $(wc -l <"${HW}/modalias") device aliases"
	exit 0
fi

SKIFF_WORKSPACE=${SKIFF_WORKSPACE:-deck}
WORK=${NEPTUNE_WORK:-./workspaces/.neptune}/trim
FRAG=./workspaces/.config_${SKIFF_WORKSPACE}/kernel/config
CROSS=$(pwd)/workspaces/${SKIFF_WORKSPACE}/host/bin/x86_64-buildroot-linux-gnu-
BUILT_MODULES=$(find "./workspaces/${SKIFF_WORKSPACE}/target/lib/modules" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n1)

src_url=$(sed -n -E 's|^# (https://.*/sources/.*\.src\.tar\.gz)$|\1|p' "${DECK}/buildroot/kernel")
pkg_url=$(sed -E 's|/sources/([^/]+)/(.*)\.src\.tar\.gz$|/\1/os/x86_64/\2-x86_64.pkg.tar.zst|' <<<"${src_url}")
tarball=$(sed -n -E 's|^BR2_LINUX_KERNEL_CUSTOM_TARBALL_LOCATION=".*/([^/"]+)"$|\1|p' "${DECK}/buildroot/kernel")
for f in "${FRAG}" "./buildroot/dl/linux/${tarball}" "${CROSS}gcc" "${HW}/modules" "${HW}/modalias"; do
	if [ ! -e "${f}" ]; then
		echo "missing ${f}: run make configure, make br/linux-source and a build, and capture a Deck" >&2
		exit 1
	fi
done
if [ -z "${src_url}" ]; then
	echo "${DECK}/buildroot/kernel lacks the source package URL comment that update_neptune.bash writes" >&2
	exit 1
fi
mkdir -p "${WORK}"
WORK=$(realpath "${WORK}")

# Valve's binary package: every module Valve builds, with its aliases.
pkg=${WORK}/$(basename "${pkg_url}")
vroot=${WORK}/valve-modules
if [ ! -f "${vroot}/.$(basename "${pkg}")" ]; then
	if [ ! -f "${pkg}" ]; then
		curl -fL --retry 3 -o "${pkg}.partial" "${pkg_url}"
		mv "${pkg}.partial" "${pkg}"
	fi
	rm -rf "${vroot}"
	mkdir -p "${vroot}/lib"
	tar -C "${vroot}" --zstd -xf "${pkg}" usr/lib/modules
	ln -s ../usr/lib/modules "${vroot}/lib/modules"
	depmod -b "${vroot}" "$(ls "${vroot}/usr/lib/modules")"
	touch "${vroot}/.$(basename "${pkg}")"
fi
vdir=$(find "${vroot}/usr/lib/modules" -mindepth 1 -maxdepth 1 -type d | head -n1)
moddirs=("${vdir}")
if [ -n "${BUILT_MODULES}" ] && [ -f "${BUILT_MODULES}/modules.alias" ]; then
	moddirs+=("${BUILT_MODULES}")
fi

# Modules the captured Decks use: loaded ones, and every match of a device alias.
{
	cat "${HW}/modules"
	for d in "${moddirs[@]}"; do
		root=${d%/lib/modules/*}
		root=${root%/usr}
		while read -r a; do
			modprobe -d "${root}" -S "$(basename "${d}")" -R "${a}" </dev/null 2>/dev/null || true
		done <"${HW}/modalias"
	done
} | tr - _ | sort -u >"${WORK}/deck-modules"

# Choose the trimmed modules, then keep the dependencies of every other module.
cat "${moddirs[@]/%//modules.alias}" >"${WORK}/modules.alias"
cat "${moddirs[@]/%//modules.dep}" >"${WORK}/modules.dep"
awk -v deck="${WORK}/deck-modules" -v trimmed="${WORK}/trimmed" -v lsmod="${WORK}/lsmod" \
	-v upward="${WORK}/trimmed.upward" '
	function modname(path) {
		sub(/^.*\//, "", path)
		sub(/\.ko(\.[a-z]+)?:?$/, "", path)
		gsub(/-/, "_", path)
		return path
	}
	BEGIN {
		split("acpi auxiliary bcma cdx cpu cxl dfl dmi eisa hdaudio i2c i3c ieee1394 " \
			"ishtp isa mcb mei mhi nd of pci pcmcia platform pnp rpmsg sdw serio " \
			"spi ssam ssb tbsvc tee vfio_pci virtio vmbus wmi x86cpu xen xenbus", f)
		for (i in f) fixed[f[i]] = 1
		while ((getline m < deck) > 0) used[m] = 1
	}
	FNR == 1 { file++ }
	file == 1 && $1 == "alias" {
		m = $3; gsub(/-/, "_", m)
		bus = $2; sub(/[:*-].*$/, "", bus)
		if (!(m in fixed_only)) fixed_only[m] = 1
		if (!(bus in fixed)) fixed_only[m] = 0
		next
	}
	file == 2 {
		m = modname($1)
		all[m] = 1
		if (!(m in dir)) { p = $1; sub(/\/[^\/]*$/, "", p); dir[m] = p }
		for (i = 2; i <= NF; i++) {
			d1 = modname($i)
			deps[m] = deps[m] " " d1
			users[d1] = users[d1] " " m
		}
	}
	END {
		for (m in fixed_only) if (fixed_only[m] && !(m in used)) trim[m] = 1
		# A module without aliases under the directory of a trimmed driver,
		# such as iwlmvm under iwlwifi, serves only that hardware.
		do {
			changed = 0
			for (m in all) {
				if ((m in trim) || (m in fixed_only) || (m in used)) continue
				n = split(deps[m], d, " ")
				for (i = 1; i <= n; i++) {
					if ((d[i] in trim) && index(dir[m] "/", dir[d[i]] "/") == 1) {
						trim[m] = 1; print m > upward; changed = 1; break
					}
				}
			}
		} while (changed)
		# A module without aliases whose every user is trimmed, such as mdev
		# under kvmgt, serves nothing the Deck keeps.
		do {
			changed = 0
			for (m in all) {
				if ((m in trim) || (m in fixed_only) || (m in used) || !(m in users)) continue
				n = split(users[m], u, " ")
				for (i = 1; i <= n && (u[i] in trim); i++) ;
				if (i > n) { trim[m] = 1; print m > upward; changed = 1 }
			}
		} while (changed)
		do {
			changed = 0
			for (m in all) {
				if (m in trim) continue
				n = split(deps[m], d, " ")
				for (i = 1; i <= n; i++) if (d[i] in trim) { delete trim[d[i]]; changed = 1 }
			}
		} while (changed)
		print "Module Size Used by" > lsmod
		for (m in all) {
			if (m in trim) print m > trimmed
			else print m " 0 0" > lsmod
		}
	}
' "${WORK}/modules.alias" "${WORK}/modules.dep"
sort -o "${WORK}/trimmed" "${WORK}/trimmed"

# Unpack the kernel source once per tarball; Buildroot builds in its tree.
src=${WORK}/src-${tarball%.tar.gz}
if [ ! -d "${src}" ]; then
	rm -rf "${src}.partial"
	mkdir -p "${src}.partial"
	tar -C "${src}.partial" --strip-components=1 -xzf "./buildroot/dl/linux/${tarball}"
	mv "${src}.partial" "${src}"
fi
out=${WORK}/out
kmake() {
	make -s -C "${src}" O="${out}" ARCH=x86_64 CROSS_COMPILE="${CROSS}" "$@"
}
merge() {
	"${src}/scripts/kconfig/merge_config.sh" -m -O "${out}" "${out}/.config" "$@" >/dev/null
	kmake olddefconfig
}

# The untrimmed config: Valve's base and every layer fragment but this one.
rm -rf "${out}"
mkdir -p "${out}"
awk '/^# Configuration from /{ skip = ($0 ~ /\/valve\/deck\/kernel\/05-trim$/) } !skip' \
	"${FRAG}" >"${WORK}/fragments"
cp "${DECK}/resources/linux-neptune.config" "${out}/.config"
merge "${WORK}/fragments"
cp "${out}/.config" "${WORK}/config.untrimmed"

# localmodconfig also disables every module option whose module it cannot
# name, such as one neither module tree builds. Run it once keeping every known
# module: what that run disables is unmapped, not hardware, and stays.
{ cat "${WORK}/lsmod"; sed 's/$/ 0 0/' "${WORK}/trimmed"; } >"${WORK}/lsmod.all"
kmake LSMOD="${WORK}/lsmod.all" localmodconfig < <(yes '') >"${WORK}/localmodconfig.log" 2>&1
cp "${out}/.config" "${WORK}/config.unmapped"
cp "${WORK}/config.untrimmed" "${out}/.config"

# Trim, then restore what the Deck layer asks for by name.
kmake LSMOD="${WORK}/lsmod" localmodconfig < <(yes '') >>"${WORK}/localmodconfig.log" 2>&1
merge "${DECK}/kernel/02-neptune" "${DECK}/kernel/04-keep"
cp "${out}/.config" "${WORK}/config.trimmed"

# Kconfig ignores a fragment's value for a symbol without a prompt, such as
# one only a select sets, so only prompted symbols must survive.
find "${src}" -name 'Kconfig*' -exec awk '
	/^[ \t]*(menu)?config[ \t]/ { sym = $2 }
	sym != "" && /^[ \t]+((bool|tristate|int|hex|string)[ \t]+"|prompt[ \t])/ { print "CONFIG_" sym }
' {} + | sort -u >"${WORK}/prompted"
lost=0
while IFS='=' read -r k v; do
	if ! grep -qxF "${k}" "${WORK}/prompted"; then
		continue
	fi
	want=$(sed -n "s/^${k}=//p" "${WORK}/config.untrimmed")
	got=$(sed -n "s/^${k}=//p" "${WORK}/config.trimmed")
	if [ "${want}" = "${v}" ] && [ "${got}" != "${v}" ] && [ "${got}" != y ]; then
		echo "${k}=${v} is ${got:-unset} after the trim; keep its dependency in kernel/04-keep" >&2
		lost=1
	fi
done < <(grep -hE '^CONFIG_[A-Za-z0-9_]+=[ym]$' "${DECK}/kernel/02-neptune" "${DECK}/kernel/04-keep")
if [ "${lost}" = 1 ]; then
	exit 1
fi

enabled() { sed -n -E 's/^(CONFIG_[A-Za-z0-9_]+)=[ym]$/\1/p' "$1" | sort; }
trim_options=$(comm -23 \
	<(sed -n -E 's/^(CONFIG_[A-Za-z0-9_]+)=m$/\1/p' "${WORK}/config.untrimmed" | sort) \
	<(enabled "${WORK}/config.trimmed") |
	comm -12 - <(enabled "${WORK}/config.unmapped"))
{
	echo "# Generated by scripts/trim_kernel_config.bash from hardware/. Do not edit:"
	echo "# add options the Deck needs to kernel/04-keep and run the script again."
	sed 's/.*/# & is not set/' <<<"${trim_options}"
} >"${DECK}/kernel/05-trim"

# Check the fragment as Buildroot applies it, after 04-keep and before the
# layers that follow valve/deck.
awk -v trim="${DECK}/kernel/05-trim" '
	function insert() { while ((getline l < trim) > 0) print l; done = 1 }
	/^# Configuration from / {
		indeck = ($0 ~ /\/valve\/deck\/kernel\//)
		if (seen && !indeck && !done) insert()
		if (indeck) seen = 1
	}
	{ print }
	END { if (!done) insert() }
' "${WORK}/fragments" >"${WORK}/fragments.trimmed"
cp "${DECK}/resources/linux-neptune.config" "${out}/.config"
merge "${WORK}/fragments.trimmed"
cp "${out}/.config" "${WORK}/config.final"

count() { grep -c '=m$' "$1"; }
echo "modules trimmed by alias: $(wc -l <"${WORK}/trimmed") of $(wc -l <"${WORK}/lsmod" | awk '{print $1 - 1}') kept"
echo "module options: $(count "${WORK}/config.untrimmed") untrimmed, $(count "${WORK}/config.final") as built"
echo "kernel/05-trim: $(grep -c '^# CONFIG' "${DECK}/kernel/05-trim") options"
readded=$(comm -12 <(sed 's/^# \(CONFIG_[A-Za-z0-9_]*\) is not set$/\1/' "${DECK}/kernel/05-trim" | sort) \
	<(sed -n -E 's/^(CONFIG_[A-Za-z0-9_]+)=[ym]$/\1/p' "${WORK}/config.final" | sort))
if [ -n "${readded}" ]; then
	echo "enabled again by later layers or selects:"
	sed 's/^/  /' <<<"${readded}"
fi
