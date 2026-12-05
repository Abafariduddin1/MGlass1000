#!/usr/bin/env bash
set -euo pipefail
# Explicit candidates only: never recursively select a dSYM Mach-O file.
source_path='.theos/obj/MangaGlass.dylib'
if [[ ! -f "$source_path" ]]; then source_path='.theos/obj/arm64/MangaGlass.dylib'; fi
[[ -f "$source_path" ]] || { echo 'Compiled MangaGlass.dylib was not found.' >&2; exit 1; }
file "$source_path"
otool -hv "$source_path" | awk '/DYLIB/ { found=1 } END { exit !found }'
lipo "$source_path" -verify_arch arm64
# Verify critical Liquid Glass & repaint hooks are linked into the final arm64 binary
# (NSString literals with non-ASCII chars like '·' live in __TEXT,__ustring as UTF-16-LE).
python3 - "$source_path" <<'PY'
import sys
data = open(sys.argv[1], 'rb').read()
needles = [
    'MangaGlass 3.9.1',
    'UIDesignRequiresCompatibility',
    'MGSystemTabBar',
    'configurationWithUniformRadius:',
    'NowPlayingBarContainerViewController',
    'Native UITabBar',
    'Liquid Capsule',
]
missing = [n for n in needles if n.encode('utf-8') not in data and n.encode('utf-16-le') not in data]
if missing:
    sys.stderr.write(f"Missing expected binary strings: {missing}\n")
    sys.exit(1)
print(f"Verified arm64 dylib ({len(data)} bytes) contains all {len(needles)} 3.9.1 Liquid Glass hooks.")
PY
mkdir -p output
cp "$source_path" output/MangaGlass.dylib
