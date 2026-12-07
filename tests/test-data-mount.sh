#!/usr/bin/env bash
# Integration test on a disposable GPT loop device on the Actions runner.
set -eo pipefail
work=$(mktemp -d)
disk=
cleanup() {
    mountpoint -q "$work/downloads" && umount "$work/downloads"
    mountpoint -q "$work/data" && umount "$work/data"
    if [[ -n $disk ]]; then losetup -d "$disk"; fi
    rm -rf "$work"
}
trap cleanup EXIT
truncate -s 96M "$work/emmc.img"
printf 'label: gpt\n6: start=2048, type=linux, name="data"\n' | sfdisk "$work/emmc.img"
disk=$(losetup --find --show --partscan "$work/emmc.img")
udevadm settle
partition=${disk}p6
test -b "$partition"

# Run the shipped init script against the loop device and private mountpoints.
sed -n '/^cat > "\$DATA_INIT" /,/^EOF$/{ /^cat >/d; /^EOF$/d; p; }' \
    scripts/diy-openwrt-25.12.sh | sed \
    -e "s|/dev/mmcblk0p6|$partition|g" -e "s|/dev/mmcblk0|$disk|g" \
    -e "s|/sys/class/block/mmcblk0p6|/sys/class/block/${partition##*/}|g" \
    -e "s|STORAGE_MOUNT=/data|STORAGE_MOUNT=$work/data|" \
    -e "s|/mnt/data|$work/downloads|g" > "$work/init"
source "$work/init"
log() { echo "$*" >&2; }
# Per-WebUI users are created by the target APKs.
prepare_gallery_downloads() { :; }

# Exercise the storage check Thunder uses before launching its core.
source "${1:?pass the Thunder init script}"
config_get() {
    case "$3" in
        path) printf -v "$1" '%s' "$work/downloads" ;;
        device) printf -v "$1" '%s' "$partition" ;;
    esac
}
check_thunder_storage() {
    local storage_error=
    check_storage_mount test "$work/downloads/thunder"
    [[ -z $storage_error ]]
}

if check_thunder_storage; then exit 1; fi
[[ $(data_filesystem) == blank ]]
initialize_storage
is_mounted "$work/data"
is_mounted "$work/downloads"
check_thunder_storage
[[ $(data_filesystem) == ext4 ]]
echo preserved > "$work/downloads/marker"
umount "$work/downloads" "$work/data"
initialize_storage
grep -qx preserved "$work/data/marker"
check_thunder_storage
umount "$work/downloads" "$work/data"

# No writes to an already formatted, unsupported p6.
mkswap -f "$partition"
if initialize_storage; then exit 1; fi
[[ $(blkid -p -s TYPE -o value "$partition") == swap ]]
