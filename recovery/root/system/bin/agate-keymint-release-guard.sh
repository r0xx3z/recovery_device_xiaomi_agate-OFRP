#!/system/bin/sh

log() { echo "agate-keymint-release-guard: $*" > /dev/kmsg 2>/dev/null; }

rom_release=$(getprop sys.prepdecrypt.agate.release)
[ -n "$rom_release" ] || {
    log "no saved system release; nothing to restore"
    exit 0
}

# foxstart publishes orangefox.system.release after it has read and applied
# its ROM-detection properties. Wait for that point before restoring agate's
# system release, so foxstart cannot overwrite it again afterwards.
i=0
while [ "$i" -lt 60 ]; do
    [ -n "$(getprop orangefox.system.release)" ] && break
    sleep 0.5
    i=$((i + 1))
done

if [ -z "$(getprop orangefox.system.release)" ]; then
    log "timed out waiting for foxstart ROM detection"
    exit 0
fi

if [ "$(getprop ro.build.version.release)" != "$rom_release" ]; then
    if resetprop -n ro.build.version.release "$rom_release" 2>/dev/null ||
       resetprop ro.build.version.release "$rom_release" 2>/dev/null; then
        log "restored ro.build.version.release=$rom_release after foxstart"
    else
        log "failed to restore ro.build.version.release=$rom_release"
    fi
else
    log "ro.build.version.release already matches system release $rom_release"
fi
