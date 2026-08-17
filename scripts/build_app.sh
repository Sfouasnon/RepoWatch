#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
configuration="${1:-release}"

cd "$project_dir"
swift build -c "$configuration"

binary_path="$(swift build -c "$configuration" --show-bin-path)/RepoWatch"
app_dir="$project_dir/dist/RepoWatch.app"
contents_dir="$app_dir/Contents"

if [[ "$app_dir" == "$project_dir/dist/RepoWatch.app" ]]; then
    rm -rf "$app_dir"
fi
mkdir -p "$contents_dir/MacOS" "$contents_dir/Resources"
cp "$binary_path" "$contents_dir/MacOS/RepoWatch"
cp "$project_dir/Resources/Info.plist" "$contents_dir/Info.plist"
cp "$project_dir/Resources/AppIcon.icns" "$contents_dir/Resources/AppIcon.icns"
chmod +x "$contents_dir/MacOS/RepoWatch"

codesign --force --deep --sign - "$app_dir"
echo "$app_dir"
