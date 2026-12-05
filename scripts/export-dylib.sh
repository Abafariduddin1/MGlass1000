#!/usr/bin/env bash
set -euo pipefail
# Explicit candidates only: never recursively select a dSYM Mach-O file.
source_path='.theos/obj/MangaGlass.dylib'
if [[ ! -f "$source_path" ]]; then source_path='.theos/obj/arm64/MangaGlass.dylib'; fi
[[ -f "$source_path" ]] || { echo 'Compiled MangaGlass.dylib was not found.' >&2; exit 1; }
file "$source_path"
otool -hv "$source_path" | awk '/DYLIB/ { found=1 } END { exit !found }'
lipo "$source_path" -verify_arch arm64
# Verify critical Liquid Glass & repaint hooks are linked into the final arm64 binary.
for needle in 'MangaGlass 3.9.0' 'UIDesignRequiresCompatibility' 'MGSystemTabBar' 'configurationWithUniformRadius:' 'NowPlayingBarContainerViewController'; do
    strings "$source_path" | grep -qF "$needle" || { echo "Missing expected binary string: $needle" >&2; exit 1; }
done
echo "Verified arm64 dylib binary contains all 3.9.0 Liquid Glass hooks."
mkdir -p output
cp "$source_path" output/MangaGlass.dylib
