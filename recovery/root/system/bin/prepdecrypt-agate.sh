#!/system/bin/sh
# Aligns the "OS version / patch level" identity seen by the Beanpod keymaster with
# the one of the ROM actually installed, BEFORE keymaster starts.
#
# The keyblob in /metadata/vold/metadata_encryption/key is bound by the TEE to
# TAG_OS_PATCHLEVEL / TAG_VENDOR_PATCHLEVEL with the values the ROM created it with.
# The HAL compares those against what it reads from ro.build.version.security_patch
# and ro.vendor.build.security_patch (see hardware/interfaces/keymaster/4.0/support
# and android_keymaster.cpp: CheckVersionInfo -> CheckPatchLevel):
#
#   key_patchlevel <  current -> KEY_REQUIRES_UPGRADE (-62)
#   key_patchlevel >  current -> INVALID_KEY_BLOB    (-33)
#
# The recovery build carries the 2099-12-31 spoof (Hack: prevent anti rollback), so
# the HAL asks for an upgrade; the MediaTek TEE rejects it with INVALID_ARGUMENT
# (-38) and TWRP ends up with "Unable to decrypt metadata encryption".
#
# We copy the exact ROM values (never raise them), so no upgrade is needed and the
# TEE can unwrap the key. Same technique as other MTK device trees using Beanpod
# (everpal), adapted to agate.
#
# If the ROM partitions cannot be read we keep the build values and start keymaster
# anyway: the worst case is the previous behaviour, never a hang.

export PATH=/sbin:/system/bin:/system/xbin

# Idempotent: if it already ran (double trigger), do not mount anything again.
[ "$(getprop sys.prepdecrypt.agate.done)" = "1" ] && exit 0

log() { echo "prepdecrypt-agate: $*" > /dev/kmsg 2>/dev/null; }

setp() {
    [ -z "$2" ] && return 0
    [ "$(getprop "$1")" = "$2" ] && return 0
    # -n: write the property area directly instead of going through
    # property_service (init does not allow rewriting ro.*).
    if resetprop -n "$1" "$2" 2>/dev/null || resetprop "$1" "$2" 2>/dev/null; then
        log "$1=$2"
    else
        log "failed to set $1=$2"
    fi
}

# First non-empty value among several build.prop files
getv() {
    key="$1"
    shift
    for f in "$@"; do
        [ -f "$f" ] || continue
        v=$(grep -m1 "^$key=" "$f" 2>/dev/null | cut -d= -f2-)
        [ -n "$v" ] && { echo "$v"; return 0; }
    done
}

# TWRP creates the system/vendor devices while processing the fstab (super -> dm-N
# plus the by-name links). On agate they show up as /dev/block/by-name/system
# (-> dm-2) and /dev/block/by-name/vendor (-> dm-4); /dev/block/mapper does not
# always exist.
slot=$(getprop ro.boot.slot_suffix)
if [ -z "$slot" ] && [ -n "$(getprop ro.boot.slot)" ]; then
    slot="_$(getprop ro.boot.slot)"
fi

S=; V=
i=0
while [ $i -lt 24 ]; do
    for base in /dev/block/by-name /dev/block/mapper /dev/block/bootdevice/by-name; do
        for n in "$slot" "" _a _b; do
            [ -z "$S" ] && [ -b "$base/system$n" ] && S="$base/system$n"
            [ -z "$V" ] && [ -b "$base/vendor$n" ] && V="$base/vendor$n"
        done
    done
    [ -n "$S" ] && [ -n "$V" ] && break
    # If TWRP already mounted the partitions, there is no need to do it ourselves.
    [ -f /system_root/system/build.prop ] && [ -f /vendor/build.prop ] && break
    i=$((i + 1))
    sleep 0.5
done

if [ -n "$S" ]; then
    mkdir -p /tmp/pd_s
    mount -o ro "$S" /tmp/pd_s 2>/dev/null \
        || mount -t erofs -o ro "$S" /tmp/pd_s 2>/dev/null \
        || mount -t ext4 -o ro "$S" /tmp/pd_s 2>/dev/null
fi
if [ -n "$V" ]; then
    mkdir -p /tmp/pd_v
    mount -o ro "$V" /tmp/pd_v 2>/dev/null \
        || mount -t erofs -o ro "$V" /tmp/pd_v 2>/dev/null \
        || mount -t ext4 -o ro "$V" /tmp/pd_v 2>/dev/null
fi

log "partitions: system='$S' vendor='$V'"

# Possible build.prop sources: what we just mounted, or what TWRP already mounted.
SYS_PROPS="/tmp/pd_s/system/build.prop /tmp/pd_s/build.prop /tmp/pd_s/system/etc/build.prop
           /system_root/system/build.prop /system/build.prop /system_root/build.prop"
VEN_PROPS="/tmp/pd_v/build.prop /tmp/pd_v/etc/build.prop /vendor/build.prop"

rel=$(getv ro.build.version.release $SYS_PROPS)
pat=$(getv ro.build.version.security_patch $SYS_PROPS)
vpat=$(getv ro.vendor.build.security_patch $VEN_PROPS)
log "ROM: release='$rel' patch='$pat' vendor_patch='$vpat'"

# Keep the real system release available after foxstart performs its ROM
# detection. On agate, foxstart may prefer the vendor release (12) and replace
# ro.build.version.release even though system's release (17) is the KeyMint
# identity used by the installed ROM.
setp sys.prepdecrypt.agate.release "$rel"
setp ro.build.version.release "$rel"
setp ro.build.version.security_patch "$pat"
setp ro.vendor.build.security_patch "$vpat"

[ -n "$S" ] && umount /tmp/pd_s 2>/dev/null
[ -n "$V" ] && umount /tmp/pd_v 2>/dev/null
[ -z "$pat" ] && log "no patch level in the ROM; keeping the build value"

# Kick off keymaster (see init.recovery.microtrust.rc)
setprop sys.prepdecrypt.agate.done 1
log "ready, keymaster can be started"
