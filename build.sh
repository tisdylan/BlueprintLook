#!/bin/bash
set -euo pipefail

source_dir="$(cd "$(dirname "$0")" && pwd)"
destination="${1:-$(dirname "$source_dir")/Blueprint Look.app}"
destination_dir="$(cd "$(dirname "$destination")" && pwd)"
destination="$destination_dir/$(basename "$destination")"
temporary="$(mktemp -d "$destination_dir/.blueprint-build.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
bundle="$temporary/Blueprint Look.app"
preview="$bundle/Contents/PlugIns/BlueprintPreview.appex"
thumbnail="$bundle/Contents/PlugIns/BlueprintThumbnail.appex"
for target in "$bundle" "$preview" "$thumbnail"; do
    mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
    cp "$source_dir/LegacyBlockStates.json" "$source_dir/LICENSE" "$target/Contents/Resources/"
done
cp "$source_dir/Info-App.plist" "$bundle/Contents/Info.plist"
cp "$source_dir/Info-Preview.plist" "$preview/Contents/Info.plist"
cp "$source_dir/Info-Thumbnail.plist" "$thumbnail/Contents/Info.plist"

core=("$source_dir/BinaryNBT.swift" "$source_dir/Blueprint.swift" "$source_dir/SpongeSchematic.swift"
      "$source_dir/LegacySchematic.swift" "$source_dir/Materials.swift" "$source_dir/VoxelScene.swift")
compile() {
    local name="$1" packaged="$2" arch
    shift 2
    for arch in arm64 x86_64; do
        xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" -parse-as-library \
            -module-name "$name" "${core[@]}" "$@" -o "$temporary/$name-$arch"
    done
    xcrun lipo -create "$temporary/$name-arm64" "$temporary/$name-x86_64" -output "$packaged"
}

extension_flags=(-application-extension -Xlinker -e -Xlinker _NSExtensionMain)
compile BlueprintLook "$bundle/Contents/MacOS/BlueprintLook" "$source_dir/Viewer.swift" "$source_dir/Application.swift"
compile BlueprintPreview "$preview/Contents/MacOS/BlueprintPreview" "${extension_flags[@]}" "$source_dir/Viewer.swift" "$source_dir/PreviewExtension.swift"
compile BlueprintThumbnail "$thumbnail/Contents/MacOS/BlueprintThumbnail" "${extension_flags[@]}" "$source_dir/ThumbnailExtension.swift"

for target in "$preview" "$thumbnail" "$bundle"; do
    codesign --force --sign "${CODE_SIGN_IDENTITY:--}" --timestamp=none --entitlements "$source_dir/Sandbox.plist" "$target"
done
codesign --verify --deep --strict "$bundle"
if [[ -e "$destination" ]]; then
    existing_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist")
    [[ "$existing_id" == 'local.blueprintlook.viewer' ]] || { echo "The destination contains another application." >&2; exit 1; }
fi
# Publish the entire signed bundle in one filesystem operation, including on rebuild.
xcrun swift -e '
import Darwin
import Foundation
let source = CommandLine.arguments[1], destination = CommandLine.arguments[2]
let flags: UInt32 = FileManager.default.fileExists(atPath: destination) ? UInt32(RENAME_SWAP) : UInt32(RENAME_EXCL)
if renamex_np(source, destination, flags) != 0 { perror("publish blueprint viewer"); exit(1) }
' "$bundle" "$destination"
echo "$destination"
