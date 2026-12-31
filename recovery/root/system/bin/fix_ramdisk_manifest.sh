#!/system/bin/sh

set -eu
cd /

files=/ramdisk-files.txt
sums=/ramdisk-files.sha256sum
tmp_files=/tmp/ramdisk-files.txt.new
tmp_sums=/tmp/ramdisk-files.sha256sum.new

[ -f "$files" ] || exit 0

: > "$tmp_files"
while IFS= read -r entry || [ -n "$entry" ]; do
    [ -n "$entry" ] || continue
    if [ -e "$entry" ] || [ -L "$entry" ]; then
        printf '%s\n' "$entry" >> "$tmp_files"
    fi
done < "$files"

if [ -f "$sums" ]; then
    : > "$tmp_sums"
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        entry=${line#*  }
        entry=${entry#./}
        if [ -e "$entry" ] || [ -L "$entry" ]; then
            printf '%s\n' "$line" >> "$tmp_sums"
        fi
    done < "$sums"
    mv -f "$tmp_sums" "$sums"
fi

mv -f "$tmp_files" "$files"
