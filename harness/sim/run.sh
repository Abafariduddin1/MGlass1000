#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT_DIR="${1:-$ROOT/sim-output}"
BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
APP="$BUILD_DIR/MangaGlassSim.app"
mkdir -p "$APP"
cp "$ROOT/harness/sim/Info.plist" "$APP/Info.plist"

SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
ARCH="$(uname -m)"
TARGET_TRIPLE="${ARCH}-apple-ios26.0-simulator"

echo "==> Compiling MangaGlassSim ($TARGET_TRIPLE)..."
xcrun --sdk iphonesimulator clang \
    -target "$TARGET_TRIPLE" \
    -isysroot "$SDK" \
    -fobjc-arc -Wall -Wextra \
    -I"$ROOT" \
    "$ROOT/harness/sim/main.m" \
    "$ROOT/MGGlass.m" \
    "$ROOT/MGSettings.m" \
    "$ROOT/MGColorPicker.m" \
    -framework UIKit -framework Foundation -framework QuartzCore \
    -framework CoreGraphics -framework ImageIO -framework PhotosUI \
    -framework UniformTypeIdentifiers \
    -o "$APP/MangaGlassSim"

codesign --force --sign - "$APP"

echo "==> Finding available iPhone simulator..."
UDID="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
best = None
for runtime, devs in data.get("devices", {}).items():
    if "iOS" not in runtime:
        continue
    for d in devs:
        if not d.get("isAvailable"):
            continue
        name = d.get("name", "")
        if "iPhone" not in name:
            continue
        score = (1 if "Pro" in name else 0, runtime, name)
        if best is None or score > best[0]:
            best = (score, d["udid"], name, runtime)
if not best:
    sys.exit(1)
print(best[1])
sys.stderr.write(f"Selected simulator: {best[2]} ({best[3]}) [{best[1]}]\n")
')"

xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl ui "$UDID" appearance dark || true
xcrun simctl install "$UDID" "$APP"

BUNDLE_ID="com.spotify.client.mangaglass-sim"
APP_DATA="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)"
APP_DOCS="$APP_DATA/Documents"
mkdir -p "$APP_DOCS"
rm -f "$APP_DOCS"/stage*.ready "$APP_DOCS"/stage*.done "$APP_DOCS"/report.json "$OUT_DIR"/*.png "$OUT_DIR"/report.json

echo "==> Launching MangaGlassSim on simulator (docs: $APP_DOCS)..."
xcrun simctl launch "$UDID" "$BUNDLE_ID"

wait_for() {
    local file="$1"
    local max_wait="${2:-30}"
    local i=0
    while [[ ! -f "$file" && $i -lt $((max_wait * 4)) ]]; do
        sleep 0.25
        i=$((i + 1))
    done
    if [[ ! -f "$file" ]]; then
        echo "Timed out waiting for $file" >&2
        xcrun simctl io "$UDID" screenshot "$OUT_DIR/timeout-debug.png" || true
        ls -la "$APP_DOCS" >&2 || true
        exit 1
    fi
}

wait_for "$APP_DOCS/stage1.ready" 30
xcrun simctl io "$UDID" screenshot "$OUT_DIR/01-home-glass.png"
echo "Captured 01-home-glass.png"
touch "$APP_DOCS/stage1.done"

wait_for "$APP_DOCS/stage2.ready" 30
xcrun simctl io "$UDID" screenshot "$OUT_DIR/02-scrolled-library.png"
echo "Captured 02-scrolled-library.png"
touch "$APP_DOCS/stage2.done"

wait_for "$APP_DOCS/stage3.ready" 30
xcrun simctl io "$UDID" screenshot "$OUT_DIR/03-settings-diag.png"
echo "Captured 03-settings-diag.png"

cp "$APP_DOCS/report.json" "$OUT_DIR/report.json"

xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
xcrun simctl shutdown "$UDID" || true

echo "==> Runtime Verification Report:"
cat "$OUT_DIR/report.json"

python3 - "$OUT_DIR/report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
checks = [
    ("plistPatched", bool(r.get("plistPatched"))),
    ("useNativeLiquidGlass", bool(r.get("useNativeLiquidGlass"))),
    ("mainTabBarHasPlatter", bool(r.get("mainTabBarHasPlatter"))),
    ("miniGlassEffectClass", "Glass" in str(r.get("miniGlassEffectClass", ""))),
    ("miniCardLayerBgIsNull", bool(r.get("miniCardLayerBgIsNull"))),
    ("scrolledHeaderLayerBgIsNull", bool(r.get("scrolledHeaderLayerBgIsNull"))),
    ("libraryWrapperLayerBgIsNull", bool(r.get("libraryWrapperLayerBgIsNull"))),
    ("libraryCellLayerBgIsNull", bool(r.get("libraryCellLayerBgIsNull"))),
]
failed = [name for name, ok in checks if not ok]
if failed:
    sys.stderr.write(f"FAILED SIMULATOR ASSERTIONS: {failed}\n")
    sys.exit(1)
print("ALL iOS 26 SIMULATOR ASSERTIONS PASSED!")
PY
