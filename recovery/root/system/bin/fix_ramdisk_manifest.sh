#!/system/bin/sh

set -eu
cd /

files=/ramdisk-files.txt
sums=/ramdisk-files.sha256sum
tmp_files=/tmp/ramdisk-files.txt.new
tmp_sums=/tmp/ramdisk-files.sha256sum.new
skip_paths='vendor/lib/modules/1.1/modules.devname
vendor/lib/modules/1.1/modules.dep
vendor/lib/modules/1.1/modules.dep.bin
vendor/lib/modules/1.1/modules.softdep
vendor/lib/modules/1.1/modules.symbols
vendor/lib/modules/1.1/modules.alias.bin
vendor/lib/modules/1.1/modules.builtin.bin
vendor/lib/modules/1.1/modules.symbols.bin
vendor/lib/modules/1.1/modules.alias
vendor/lib/modules/1.1/modules.builtin.alias.bin'

[ -f "$files" ] || exit 0

awk -v skip_paths="$skip_paths" '
    BEGIN {
        count = split(skip_paths, paths, "\n")
        for (i = 1; i <= count; i++)
            skip[paths[i]] = 1
    }
    !skip[$0] { print }
' "$files" > "$tmp_files"

if [ -f "$sums" ]; then
    awk -v skip_paths="$skip_paths" '
        BEGIN {
            count = split(skip_paths, paths, "\n")
            for (i = 1; i <= count; i++)
                skip["./" paths[i]] = 1
        }
        !skip[$2] { print }
    ' "$sums" > "$tmp_sums"
    mv -f "$tmp_sums" "$sums"
fi

mv -f "$tmp_files" "$files"
