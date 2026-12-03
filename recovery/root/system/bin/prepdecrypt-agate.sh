#!/system/bin/sh
# Alinea la identidad "OS version / patch level" que ve el keymaster Beanpod con la de
# la ROM realmente instalada, ANTES de que keymaster arranque.
#
# El keyblob de /metadata/vold/metadata_encryption/key queda atado por el TEE a
# TAG_OS_PATCHLEVEL / TAG_VENDOR_PATCHLEVEL con los que lo creo la ROM. El HAL compara
# esos valores con los que saca de ro.build.version.security_patch y
# ro.vendor.build.security_patch (ver hardware/interfaces/keymaster/4.0/support y
# android_keymaster.cpp: CheckVersionInfo -> CheckPatchLevel):
#
#   key_patchlevel <  current -> KEY_REQUIRES_UPGRADE (-62)
#   key_patchlevel >  current -> INVALID_KEY_BLOB    (-33)
#
# El recovery trae el "spoof" 2099-12-31 (Hack: prevent anti rollback), asi que el HAL
# pide upgrade; el upgrade en el TEE de MediaTek se rechaza con INVALID_ARGUMENT (-38) y
# TWRP termina en "Unable to decrypt metadata encryption".
#
# Copiamos los valores exactos de la ROM (nunca los subimos), de modo que no haga falta
# ningun upgrade y el TEE pueda desenvolver la clave. Es la misma tecnica que usan otros
# device trees MTK con Beanpod (everpal), adaptada a agate.
#
# Si las particiones de la ROM no se pueden leer, se dejan los valores del build y se
# arranca keymaster igual: el peor caso es el comportamiento anterior, nunca un cuelgue.

export PATH=/sbin:/system/bin:/system/xbin

# Idempotente: si ya corrio (doble trigger), no volver a montar nada.
[ "$(getprop sys.prepdecrypt.agate.done)" = "1" ] && exit 0

log() { echo "prepdecrypt-agate: $*" > /dev/kmsg 2>/dev/null; }

setp() {
    [ -z "$2" ] && return 0
    [ "$(getprop "$1")" = "$2" ] && return 0
    # -n: escribir el area de propiedades directamente, sin pasar por
    # property_service (init no deja reescribir ro.*).
    if resetprop -n "$1" "$2" 2>/dev/null || resetprop "$1" "$2" 2>/dev/null; then
        log "$1=$2"
    else
        log "no se pudo fijar $1=$2"
    fi
}

# Primer valor no vacio entre varios ficheros build.prop
getv() {
    key="$1"
    shift
    for f in "$@"; do
        [ -f "$f" ] || continue
        v=$(grep -m1 "^$key=" "$f" 2>/dev/null | cut -d= -f2-)
        [ -n "$v" ] && { echo "$v"; return 0; }
    done
}

# Los devices de system/vendor los crea TWRP al procesar el fstab (super -> dm-N y
# enlaces by-name). En agate aparecen como /dev/block/by-name/system (-> dm-2) y
# /dev/block/by-name/vendor (-> dm-4); /dev/block/mapper no siempre existe.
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
    # Si TWRP ya monto las particiones, no hace falta montarlas nosotros.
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

log "particiones: system='$S' vendor='$V'"

# Fuentes posibles de build.prop: lo que acabamos de montar o lo que TWRP ya monto.
SYS_PROPS="/tmp/pd_s/system/build.prop /tmp/pd_s/build.prop /tmp/pd_s/system/etc/build.prop
           /system_root/system/build.prop /system/build.prop /system_root/build.prop"
VEN_PROPS="/tmp/pd_v/build.prop /tmp/pd_v/etc/build.prop /vendor/build.prop"

rel=$(getv ro.build.version.release $SYS_PROPS)
pat=$(getv ro.build.version.security_patch $SYS_PROPS)
vpat=$(getv ro.vendor.build.security_patch $VEN_PROPS)
log "ROM: release='$rel' patch='$pat' vendor_patch='$vpat'"

setp ro.build.version.release "$rel"
setp ro.build.version.security_patch "$pat"
setp ro.vendor.build.security_patch "$vpat"

[ -n "$S" ] && umount /tmp/pd_s 2>/dev/null
[ -n "$V" ] && umount /tmp/pd_v 2>/dev/null
[ -z "$pat" ] && log "sin patch de la ROM; se mantiene el valor del build"

# Dispara el arranque de keymaster (ver init.recovery.microtrust.rc)
setprop sys.prepdecrypt.agate.done 1
log "listo, se puede arrancar keymaster"
