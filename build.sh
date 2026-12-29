#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-$PWD/build}"
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
src="$(cd Chrome && pwd -P)"
extension="$out/SekmeSesleri"
if [[ "$out" == "$src" || "$out" == "$src/"* || -L "$extension" || "$extension" -ef "$src" ]]; then
    echo "Chrome kaynak klasöründen ayrı bir çıktı klasörü seç." >&2
    exit 1
fi
if [[ -d "$extension" && -n "$(find "$extension" -type l -print)" ]]; then
    echo "Yardımcı klasöründe sembolik bağlantı var. Farklı bir çıktı klasörü seç." >&2
    exit 1
fi
app="$out/SekmeSesleri.app"
bin="$app/Contents/MacOS"
mkdir -p "$bin" "$app/Contents/Resources" "$out/Modules"
cp Info.plist "$app/Contents/"
flags=(-parse-as-library -swift-version 5 -module-cache-path "$out/Modules" -target arm64-apple-macosx26.0)
swiftc "${flags[@]}" Identity.swift Host.swift -o "$bin/TabBridge"
swiftc "${flags[@]}" Identity.swift PanelGeometry.swift Mixer.swift AppAudio.swift AppDiscovery.swift PlayerVolume.swift AppGain.swift OutputVolume.swift Link.swift Widget.swift App.swift -o "$bin/SekmeSesleri"
codesign --force -s - --identifier local.sekmesesleri.helper "$bin/TabBridge"
codesign --force -s - "$app"
codesign --verify --deep --strict "$app"
mkdir -p "$extension"
cp -R "$src/." "$extension/"
