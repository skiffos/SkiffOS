#!/bin/bash
# Install a built intel/desktop image (including valve/deck) onto a running
# SkiffOS host over SSH: the over-the-air equivalent of
# configs/intel/desktop/scripts/install_sd.sh.
#
# usage: push_intel_desktop.bash [user@]host[:port]
#
# The image lands beside the installed ones in /mnt/persist/boot as
# bzImage-skiffos-<release> and init-skiffos-<release>.squashfs. rEFInd boots
# the newest kernel by default and lists the older ones, so the previous
# release stays one menu entry away. Each file is copied to a temporary name
# and renamed into place, and the kernel is renamed last, so an interrupted
# copy never leaves a newest kernel whose squashfs is incomplete.
#
# Environment:
#   SKIFF_WORKSPACE   workspace to install (default: default)
#   SKIFF_SSH_USER    remote user, if not given as user@host (default: root)
#   SKIFF_SSH_PORT    remote SSH port, if not given as host:port (default: from ssh config)
set -eo pipefail

SSH_DEST=${1%%:*}
if [ -z "${SSH_DEST}" ]; then
    echo "usage: $0 [user@]host[:port]"
    exit 1
fi
if [[ ${SSH_DEST} != *@* ]]; then
    SSH_DEST=${SKIFF_SSH_USER:-root}@${SSH_DEST}
fi
SSH_PORT=${SKIFF_SSH_PORT}
if [[ $1 == *:* ]]; then
    SSH_PORT=${1##*:}
fi
# Pass -p only for an explicit port: it overrides Port in ~/.ssh/config.
SSH_CMD=(ssh)
if [ -n "${SSH_PORT}" ]; then
    SSH_CMD+=(-p "${SSH_PORT}")
fi
BOOT_DIR=/mnt/persist/boot

if [ ! -d ./workspaces ]; then
    echo "please run from the SkiffOS root: ./scripts/push_intel_desktop.bash"
    exit 1
fi

SKIFF_ROOT=${SKIFF_ROOT:-.}
SKIFF_WORKSPACE=${SKIFF_WORKSPACE:-default}
IMAGES_DIR=${SKIFF_ROOT}/workspaces/${SKIFF_WORKSPACE}/images
UIMG_PATH=${IMAGES_DIR}/bzImage
SQUASHFS_PATH=${IMAGES_DIR}/rootfs.squashfs
SKIFF_INIT_DIR=${IMAGES_DIR}/skiff-init
BOOT_PART_DIR=${IMAGES_DIR}/boot_part

for f in "${IMAGES_DIR}/skiff-release" "${UIMG_PATH}" "${SQUASHFS_PATH}" \
    "${SKIFF_INIT_DIR}/skiff-init-squashfs"; do
    if [ ! -f "$f" ]; then
        echo "$f not found, make sure Buildroot is done compiling."
        exit 1
    fi
done

skiff_release=$(grep "^VERSION=" "${IMAGES_DIR}/skiff-release" | cut -d= -f2)
# add -1 to the end of the release to avoid refind problems
skiff_release="${skiff_release}-1"
kernel_name=bzImage-skiffos-${skiff_release}
squashfs_name=init-skiffos-${skiff_release}.squashfs
echo "Installing ${skiff_release} to ${SSH_DEST}:${BOOT_DIR}${SSH_PORT:+ (port ${SSH_PORT})}"

remote() {
    "${SSH_CMD[@]}" "${SSH_DEST}" "bash -s"
}
# copy_to copies a file or directory $1 to BOOT_DIR/$2 on the target.
copy_to() {
    rsync -rv --progress --inplace -e "${SSH_CMD[*]}" "$1" "${SSH_DEST}:${BOOT_DIR}/$2"
}

payload=("${UIMG_PATH}" "${SQUASHFS_PATH}" "${SKIFF_INIT_DIR}")
if [ -d "${BOOT_PART_DIR}" ]; then
    payload+=("${BOOT_PART_DIR}")
fi
need_kb=$(du -sk --apparent-size "${payload[@]}" | awk '{s += $1} END {print s}')
remote <<EOF
set -e
test -d ${BOOT_DIR} || { echo "${BOOT_DIR} does not exist on the target"; exit 1; }
free_kb=\$(df -Pk ${BOOT_DIR} | awk 'NR == 2 {print \$4}')
if [ "\$free_kb" -lt $((need_kb + 1024 * 1024)) ]; then
    echo "${BOOT_DIR} has \$((free_kb / 1024)) MiB free; the image needs $((need_kb / 1024)) MiB plus 1 GiB headroom."
    echo "Delete old bzImage-skiffos-* and init-skiffos-*.squashfs pairs you no longer need."
    exit 1
fi
EOF

if [ -d "${BOOT_PART_DIR}" ]; then
    echo "Copying boot_part..."
    copy_to "${BOOT_PART_DIR}/" .boot_part.partial/
fi
echo "Copying skiff-init..."
copy_to "${SKIFF_INIT_DIR}/" .skiff-init.partial/
echo "Copying squashfs..."
copy_to "${SQUASHFS_PATH}" ".${squashfs_name}.partial"
echo "Copying kernel..."
copy_to "${UIMG_PATH}" ".${kernel_name}.partial"

# Each file was copied to a .partial name; rename them into place.
echo "Committing ${skiff_release}..."
remote <<EOF
set -e
cd ${BOOT_DIR}
sync
# rename, not cp, so a running skiff-init binary is replaced, not rewritten
if [ -d .boot_part.partial ]; then
    for f in .boot_part.partial/*; do mv -f "\$f" ./; done
    rmdir .boot_part.partial
fi
mkdir -p skiff-init
for f in .skiff-init.partial/*; do mv -f "\$f" skiff-init/; done
rmdir .skiff-init.partial
mv .${squashfs_name}.partial ${squashfs_name}
sync
mv .${kernel_name}.partial ${kernel_name}
sync
ls -la ${BOOT_DIR}
EOF
echo "Installed ${skiff_release}. Reboot the target to boot it."
