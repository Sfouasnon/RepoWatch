#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
source_image="${1:-$project_dir/Resources/AppIcon-Source.png}"
iconset_dir="$project_dir/Resources/AppIcon.iconset"

mkdir -p "$iconset_dir"

sips -z 16 16 "$source_image" --out "$iconset_dir/icon_16x16.png" >/dev/null
sips -z 32 32 "$source_image" --out "$iconset_dir/icon_16x16@2x.png" >/dev/null
sips -z 32 32 "$source_image" --out "$iconset_dir/icon_32x32.png" >/dev/null
sips -z 64 64 "$source_image" --out "$iconset_dir/icon_32x32@2x.png" >/dev/null
sips -z 128 128 "$source_image" --out "$iconset_dir/icon_128x128.png" >/dev/null
sips -z 256 256 "$source_image" --out "$iconset_dir/icon_128x128@2x.png" >/dev/null
sips -z 256 256 "$source_image" --out "$iconset_dir/icon_256x256.png" >/dev/null
sips -z 512 512 "$source_image" --out "$iconset_dir/icon_256x256@2x.png" >/dev/null
sips -z 512 512 "$source_image" --out "$iconset_dir/icon_512x512.png" >/dev/null
sips -z 1024 1024 "$source_image" --out "$iconset_dir/icon_512x512@2x.png" >/dev/null

iconutil -c icns "$iconset_dir" -o "$project_dir/Resources/AppIcon.icns"
cp "$project_dir/Resources/AppIcon.icns" "$project_dir/Sources/RepoWatchApp/Resources/AppIcon.icns"
echo "$project_dir/Resources/AppIcon.icns"
