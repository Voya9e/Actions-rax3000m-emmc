#!/usr/bin/env bash
set -euo pipefail

# Set the router hostname and LuCI system description on first boot.
SYSTEM_DEFAULTS=package/base-files/files/etc/uci-defaults/99-rax3000m-system
mkdir -p "$(dirname "$SYSTEM_DEFAULTS")"
cat > "$SYSTEM_DEFAULTS" <<'EOF'
#!/bin/sh

uci -q set 'system.@system[0].hostname=bAIR'
uci -q set 'system.@system[0].description=A bair ef socks.'
uci commit system
exit 0
EOF
chmod 0755 "$SYSTEM_DEFAULTS"

# Keep a 41 MiB gap after the 512 MiB production partition, then use a 57 GiB data partition.
# This workflow only builds the CMCC RAX3000M eMMC profile.
GPT_IMAGE=target/linux/mediatek/image/filogic.mk
python3 - "$GPT_IMAGE" <<'PY'
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
source = path.read_text()
marker = "-N data -p 58368M@617M"
if marker not in source:
    start_marker = "$(if $(findstring emmc,$1),"
    start = source.index(start_marker)
    block_end = re.search(r"\n[ \t]*\)", source[start:])
    if block_end is None:
        raise SystemExit(f"Could not find the eMMC GPT block in {path}")
    end = start + block_end.start()
    emmc_block = source[start:end]
    pattern = re.compile(r"(^[ \t]*-t 0x2e -N production[^\n]*\\$)", re.MULTILINE)
    partition = "\n\t\t\t-t 0x83 -N data -p 58368M@617M " + chr(92)
    emmc_block, replacements = pattern.subn(
        lambda match: match.group(1) + partition,
        emmc_block,
        count=1,
    )
    if replacements != 1:
        raise SystemExit(f"Could not add the eMMC data partition to {path}")
    path.write_text(source[:start] + emmc_block + source[end:])
PY

# Keep the LAN address used by the existing RAX3000M firmware.
sed -i 's/192[.]168[.]1[.]1/192.168.6.1/g' package/base-files/files/bin/config_generate

# Supply defaults only when mac80211 generates a missing radio configuration.
WIFI_DEFAULTS=target/linux/mediatek/filogic/base-files/etc/board.d/04-rax3000m-wifi
mkdir -p "$(dirname "$WIFI_DEFAULTS")"
cat > "$WIFI_DEFAULTS" <<'EOF'
. /lib/functions/uci-defaults.sh

[ "$(board_name)" = "cmcc,rax3000m" ] || exit 0
board_config_update
# mac80211 requires a country for 5 GHz defaults. Use the world domain.
ucidef_set_country "00"
ucidef_set_wireless 2g '蓝袜子' none
ucidef_set_wireless 5g 'BlueSock' none
board_config_flush
EOF

# Set the router's default system time zone to Shanghai on first boot.
TIMEZONE_DEFAULTS=target/linux/mediatek/filogic/base-files/etc/uci-defaults/98-rax3000m-timezone
cat > "$TIMEZONE_DEFAULTS" <<'EOF'
#!/bin/sh

uci -q set 'system.@system[0].timezone=CST-8'
uci -q set 'system.@system[0].zonename=Asia/Shanghai'
uci commit system
exit 0
EOF
chmod 0755 "$TIMEZONE_DEFAULTS"

# Set LuCI's default interface language to Simplified Chinese on first boot.
LANGUAGE_DEFAULTS=target/linux/mediatek/filogic/base-files/etc/uci-defaults/97-rax3000m-luci-language
mkdir -p "$(dirname "$LANGUAGE_DEFAULTS")"
cat > "$LANGUAGE_DEFAULTS" <<'EOF'
#!/bin/sh

uci -q set 'luci.main.lang=zh_cn'
uci commit luci
exit 0
EOF
chmod 0755 "$LANGUAGE_DEFAULTS"

# Set the RAX3000M paths in the packaged defaults. A saved thunder config
# restored by sysupgrade takes precedence over these defaults.
THUNDER_FEED_DIR="${THUNDER_FEED_DIR:-/workdir/thunder/openwrt}"
THUNDER_CONFIG="$THUNDER_FEED_DIR/thunder/files/thunder.config"
sed -i \
    -e "s|^[[:blank:]]*option config_path .*|	option config_path '/mnt/data/thunder'|" \
    -e "s|^[[:blank:]]*option download_path .*|	option download_path '/mnt/data/Downloads/ThunderDownloads'|" \
    "$THUNDER_CONFIG"
grep -Eq "^[[:blank:]]*option config_path '/mnt/data/thunder'$" "$THUNDER_CONFIG"
grep -Eq "^[[:blank:]]*option download_path '/mnt/data/Downloads/ThunderDownloads'$" "$THUNDER_CONFIG"

# Supply missing options and install the board's mount guards on upgrades.
THUNDER_DEFAULTS=target/linux/mediatek/filogic/base-files/etc/uci-defaults/95-rax3000m-thunder-storage
mkdir -p "$(dirname "$THUNDER_DEFAULTS")"
cat > "$THUNDER_DEFAULTS" <<'EOF'
#!/bin/sh

[ -f /etc/config/thunder ] || exit 0

set_if_missing() {
    uci -q get "thunder.$1" >/dev/null || uci -q set "thunder.$1=$2"
}

install_storage_guard() {
    local section="$1" mountpoint="$2"
    uci -q set "thunder.$section=storage" &&
        uci -q set "thunder.$section.path=$mountpoint" &&
        uci -q set "thunder.$section.device=/dev/mmcblk0p6"
}

set_if_missing main main &&
    set_if_missing main.config_path /mnt/data/thunder &&
    set_if_missing main.download_path /mnt/data/Downloads/ThunderDownloads &&
    set_if_missing main.mount_bind_download_path /thunder &&
    install_storage_guard rax3000m_emmc /mnt/data &&
    install_storage_guard rax3000m_emmc_data /data &&
    uci -q commit thunder
EOF
chmod 0755 "$THUNDER_DEFAULTS"

# Mount the eMMC data partition and enable swap.
DATA_PLANNER=package/base-files/files/usr/libexec/rax3000m-data-plan.awk
mkdir -p "$(dirname "$DATA_PLANNER")"
cp "$(dirname "$0")/plan-rax3000m-data.awk" "$DATA_PLANNER"
DATA_INIT=package/base-files/files/etc/init.d/rax3000m-data
mkdir -p "$(dirname "$DATA_INIT")"
cat > "$DATA_INIT" <<'EOF'
#!/bin/sh /etc/rc.common

START=10
STOP=90

STORAGE_DEVICE=/dev/mmcblk0p6
STORAGE_MOUNT=/data
SWAPFILE="$STORAGE_MOUNT/swapfile"

log() {
    logger -t rax3000m-data "$*"
}

preserve_partition_table() (
    backup_dir="$2"
    mkdir -p "$backup_dir" || exit 1
    original="$backup_dir/partition-table.before.sfdisk"
    if [ -e "$original" ]; then
        cmp -s "$1" "$original" || {
            log "Current GPT differs from the preserved backup; refusing to retry"
            exit 1
        }
    else
        cp "$1" "$original.tmp" && mv "$original.tmp" "$original" || exit 1
    fi
    if [ ! -d "$backup_dir/gpt-original" ]; then
        mkdir -p "$backup_dir/gpt-pending" || exit 1
        sfdisk --backup-pt-sectors --backup-file "$backup_dir/gpt-pending/gpt" /dev/mmcblk0 || exit 1
        mv "$backup_dir/gpt-pending" "$backup_dir/gpt-original" || exit 1
    fi
    sync
)

ensure_data_partition() (
    [ -b "$STORAGE_DEVICE" ] && exit 0
    [ -b /dev/mmcblk0 ] || exit 1
    # A previous boot may have written the GPT but failed to register p6.
    label="$(sfdisk --part-label /dev/mmcblk0 6 2>/dev/null)"
    if [ "$label" = data ]; then
        partx --add --nr 6 /dev/mmcblk0 || exit 1
        [ -b "$STORAGE_DEVICE" ]
        exit $?
    fi

    [ "$(cat /sys/class/block/mmcblk0/queue/logical_block_size)" = 512 ] || exit 1
    disk_sectors="$(cat /sys/class/block/mmcblk0/size)"
    work_dir="$(mktemp -d /tmp/rax3000m-partition.XXXXXX)" || exit 1
    trap 'rm -rf "$work_dir"' EXIT
    sfdisk --dump /dev/mmcblk0 > "$work_dir/before" || exit 1
    sfdisk --verify /dev/mmcblk0 > "$work_dir/verify.log" 2>&1 || {
        log "GPT verification failed; refusing to create a partition"
        exit 1
    }
    kernel_layout=
    for number in 1 2 3 4 5; do
        start="$(cat "/sys/class/block/mmcblk0p$number/start")" || exit 1
        size="$(cat "/sys/class/block/mmcblk0p$number/size")" || exit 1
        kernel_layout="$kernel_layout$start:$size;"
    done
    plan="$(awk -v disk_sectors="$disk_sectors" -v kernel_layout="$kernel_layout" \
        -f /usr/libexec/rax3000m-data-plan.awk "$work_dir/before" 2> "$work_dir/plan.log")" || {
        log "Cannot create data partition: $(cat "$work_dir/plan.log")"
        exit 1
    }
    set -- $plan
    # Keep every original entry, including its UUID and attributes. Extend the
    # usable GPT range to the real device size before appending partition 6.
    sed "s/^last-lba:.*/last-lba: $((disk_sectors - 34))/" "$work_dir/before" > "$work_dir/after" || exit 1
    printf '/dev/mmcblk0p6 : start=%s, size=%s, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="data"\n' "$1" "$2" >> "$work_dir/after"
    sfdisk --no-act --no-reread --no-tell-kernel --wipe never --wipe-partitions never \
        /dev/mmcblk0 < "$work_dir/after" > "$work_dir/dry-run.log" 2>&1 || {
        log "Partition creation dry run failed: $(cat "$work_dir/dry-run.log")"
        exit 1
    }
    backup_dir=/etc/rax3000m-data
    preserve_partition_table "$work_dir/before" "$backup_dir" || exit 1
    log "Creating data partition in unused eMMC tail space; GPT backup saved in $backup_dir"
    sfdisk --no-reread --no-tell-kernel \
        --wipe never --wipe-partitions never /dev/mmcblk0 \
        < "$work_dir/after" > "$backup_dir/create.log" 2>&1 || exit 1
    sync
    partx --add --nr 6 /dev/mmcblk0 || exit 1
    [ -b "$STORAGE_DEVICE" ]
)

is_mounted() {
    awk -v device="$STORAGE_DEVICE" -v mountpoint="${1:-$STORAGE_MOUNT}" \
        '$1 == device && $2 == mountpoint { found = 1 } END { exit !found }' /proc/mounts
}

swap_is_active() {
    while read -r active_swap rest; do
        [ "$active_swap" -ef "$SWAPFILE" ] && return 0
    done < /proc/swaps
    return 1
}

prepare_gallery_downloads() (
    downloads=/mnt/data/Downloads
    [ ! -L "$downloads" ] || exit 1
    mkdir -p "$downloads" || exit 1
    data_fs="$(stat -c '%d' /mnt/data)" || exit 1
    [ "$(stat -c '%d' "$downloads")" = "$data_fs" ] || exit 1

    failed=0
    for service in xdlwui snare; do
        case "$service" in
            xdlwui) owner=gdl-xdl ;;
            snare) owner=gdl-snare ;;
        esac
        directory="$downloads/$service"
        if [ -L "$directory" ] ||
           { [ ! -d "$directory" ] && ! mkdir -m 0750 "$directory"; } ||
           [ "$(stat -c '%d' "$directory")" != "$data_fs" ] ||
           ! chown -h "$owner:$owner" "$directory" ||
           ! chmod u+rwx "$directory"; then
            log "Could not prepare gallery-dl download directory: $directory"
            failed=1
        fi
    done
    exit "$failed"
)

# Read all probe tags. A blank GPT partition can still have PART_ENTRY_* tags.
# Require affirmative partition identification before allowing mkfs; a failed
# probe or an inner partition table must never be treated as blank space.
data_filesystem() {
    local tags result
    tags="$(blkid -p -o export "$STORAGE_DEVICE")" || {
        log "Cannot probe data partition (blkid status $?)"
        return 1
    }
    result="$(printf '%s\n' "$tags" | awk -F= '
        /^TYPE=/ { fs = $2 }
        /^PART_ENTRY_SCHEME=gpt$/ { gpt = 1 }
        /^PART_ENTRY_NUMBER=6$/ { sixth = 1 }
        /^PART_ENTRY_NAME=data$/ { data = 1 }
        /^PTTYPE=|^PTUUID=/ { nested = 1 }
        !/^(DEVNAME|PART_ENTRY_[A-Z_]+)=/ { signature = 1 }
        END {
            if (nested) exit 1
            if (fs == "ext4" || fs == "f2fs") print fs
            else if (!signature && gpt && sixth && data) print "blank"
            else exit 1
        }')" || {
        log "Unknown or unsupported data partition signature; leaving partition untouched"
        return 1
    }
    printf '%s\n' "$result"
}

initialize_storage() {
    ensure_data_partition || return 1
    # BLKPG (used by partx) can add p6 without populating sysfs PARTNAME.
    [ "$(sfdisk --part-label /dev/mmcblk0 6 2>/dev/null)" = data ] || {
        log "Refusing to use a partition without the data partition label"
        return 1
    }
    # --raw already selects listing mode; --show is a conflicting mode.
    geometry="$(partx --nr 6 --output START,SECTORS --noheadings --raw /dev/mmcblk0)" || return 1
    set -- $geometry
    [ "$#" -eq 2 ] && [ "$1" = "$(cat /sys/class/block/mmcblk0p6/start)" ] \
        && [ "$2" = "$(cat /sys/class/block/mmcblk0p6/size)" ] || {
        log "Data partition geometry differs from the running kernel; reboot required"
        return 1
    }

    mkdir -p "$STORAGE_MOUNT" || return 1
    if ! is_mounted; then
        if awk -v target="$STORAGE_MOUNT" '$2 == target { found = 1 } END { exit !found }' /proc/mounts; then
            log "$STORAGE_MOUNT is already used by another filesystem"
            return 1
        fi
        existing_mount="$(awk -v device="$STORAGE_DEVICE" '$1 == device { print $2; exit }' /proc/mounts)"
        if [ -n "$existing_mount" ]; then
            fs_type="$(awk -v device="$STORAGE_DEVICE" '$1 == device { print $3; exit }' /proc/mounts)"
            case "$fs_type" in
                ext4|f2fs) mount --bind "$existing_mount" "$STORAGE_MOUNT" || return 1 ;;
                *) log "Unsupported data filesystem: $fs_type"; return 1 ;;
            esac
        else
            if awk -v device="$STORAGE_DEVICE" '$1 == device { found = 1 } END { exit !found }' /proc/swaps; then
                log "The data partition is in use as a swap device"
                return 1
            fi
            fs_type="$(data_filesystem)" || return 1
            if [ "$fs_type" = blank ]; then
                mkfs.ext4 -L data "$STORAGE_DEVICE" < /dev/null || return 1
                fs_type=ext4
            fi
            mount -t "$fs_type" -o noatime "$STORAGE_DEVICE" "$STORAGE_MOUNT" || return 1
        fi
    fi

    mkdir -p "$STORAGE_MOUNT/thunder" "$STORAGE_MOUNT/Downloads/ThunderDownloads" /mnt/data || return 1
    if ! is_mounted /mnt/data; then
        if awk -v target=/mnt/data '$2 == target { found = 1 } END { exit !found }' /proc/mounts; then
            log "/mnt/data is already used by another filesystem"
            return 1
        fi
        mount --bind "$STORAGE_MOUNT" /mnt/data || return 1
    fi

    # Both WebUIs run as dedicated users and require existing writable directories.
    if is_mounted /mnt/data; then
        prepare_gallery_downloads || log "Could not prepare all gallery-dl download directories"
    fi
}

enable_data_swap() (
    umask 077
    if swap_is_active; then
        log "Data partition mounted; existing swap file is already active"
        return 0
    fi
    if [ ! -e "$SWAPFILE" ]; then
        swap_tmp="$(mktemp "$STORAGE_MOUNT/.swapfile.XXXXXX")" || return 1
        trap 'rm -f "$swap_tmp"' EXIT
        dd if=/dev/zero of="$swap_tmp" bs=1M count=1024 || return 1
        chmod 0600 "$swap_tmp"
        mkswap "$swap_tmp" || return 1
        mv "$swap_tmp" "$SWAPFILE" || return 1
    fi
    chmod 0600 "$SWAPFILE"
    swapon "$SWAPFILE" || return 1

    log "Data partition mounted and swap enabled"
)

start() (
    # UCI defaults and rcS may both request startup during the first boot.
    mkdir /var/run/rax3000m-data.lock 2>/dev/null || return 0
    trap 'rmdir /var/run/rax3000m-data.lock' EXIT
    attempt=0
    while ! initialize_storage; do
        attempt=$((attempt + 1))
        [ "$attempt" -lt 30 ] || {
            log "Unable to initialize the data partition"
            return 1
        }
        sleep 2
    done
    enable_data_swap || log "Data mounted; swap setup failed"
)
EOF
chmod 0755 "$DATA_INIT"

DATA_DEFAULTS=target/linux/mediatek/filogic/base-files/etc/uci-defaults/96-rax3000m-data
cat > "$DATA_DEFAULTS" <<'EOF'
#!/bin/sh

/etc/init.d/rax3000m-data enable
# The first boot may have already passed the data service's startup slot.
/etc/init.d/rax3000m-data start 2>&1 | logger -t rax3000m-data
exit 0
EOF
chmod 0755 "$DATA_DEFAULTS"

# Default only the download paths; let the package manage its overlay install.
GALLERY_DEFAULTS=target/linux/mediatek/filogic/base-files/etc/uci-defaults/97-rax3000m-gallery-dl-storage
cat > "$GALLERY_DEFAULTS" <<'EOF'
#!/bin/sh

[ -f /etc/config/gallery-dl ] || exit 0

set_if_missing() {
    uci -q get "gallery-dl.$1" >/dev/null || uci -q set "gallery-dl.$1=$2"
}

set_if_missing main settings &&
    set_if_missing main.xdl_download_dir /mnt/data/Downloads/xdlwui &&
    set_if_missing main.snare_download_dir /mnt/data/Downloads/snare &&
    uci -q commit gallery-dl
EOF
chmod 0755 "$GALLERY_DEFAULTS"

# Add packages that are not shipped in the official OpenWrt feeds.
cp -R "$(dirname "$0")/../package/qbittorrent-enhanced-edition" package/
cat >> feeds.conf.default <<'EOF'
src-git gallerydl https://github.com/Voya9e/gallery-dl-openwrt.git;main
src-git openclash https://github.com/vernesong/OpenClash.git;dev
src-git small https://github.com/kenzok8/small-package.git
src-git diskman https://github.com/sbwml/luci-app-diskman.git
src-git footstrap https://github.com/VizzleTF/luci-theme-footstrap.git
src-git uniwrt https://github.com/Voya9e/uniwrt-luci.git;main
src-git kiddin9 https://github.com/kiddin9/op-packages.git
EOF
printf 'src-link thunder %s\n' "$THUNDER_FEED_DIR" >> feeds.conf.default
