#!/usr/bin/env bash
# deb / AppImage 使用同一份 AppStream 模板，日期取构建指定的时间或源码提交时间。
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dest=${1:?missing metainfo destination}
version=${2:?missing application version}
[[ "$version" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] || { echo "Invalid version: $version" >&2; exit 1; }

epoch=${SOURCE_DATE_EPOCH:-$(git -C "$here" log -1 --format=%ct 2>/dev/null || date +%s)}
release_date=$(date -u -d "@$epoch" +%F)
release="<release version=\"$version\" date=\"$release_date\"/>"
install -m644 "$here/$(basename "$dest")" "$dest"
sed -i "s|<releases/>|<releases>$release</releases>|" "$dest"
grep -Fq "$release" "$dest" || { echo "Missing release in $dest" >&2; exit 1; }
