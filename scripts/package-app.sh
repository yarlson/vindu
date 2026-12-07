#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VINDUD_BIN=""
VINDUCTL_BIN=""
OUTPUT_APP=""
VERSION=""
BUILD_VERSION=""
SIGN_IDENTITY="-"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --vindud)
      VINDUD_BIN="$2"
      shift 2
      ;;
    --vinductl)
      VINDUCTL_BIN="$2"
      shift 2
      ;;
    --output)
      OUTPUT_APP="$2"
      shift 2
      ;;
    --version)
      VERSION="$2"
      shift 2
      ;;
    --build-version)
      BUILD_VERSION="$2"
      shift 2
      ;;
    --sign-identity)
      SIGN_IDENTITY="$2"
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$VINDUD_BIN" || -z "$VINDUCTL_BIN" || -z "$OUTPUT_APP" ]]; then
  echo "usage: $0 --vindud <path> --vinductl <path> --output <Vindu.app> [--version <ver>] [--build-version <ver>] [--sign-identity <id>]" >&2
  exit 2
fi

if [[ -z "$VERSION" ]]; then
  VERSION="$("$VINDUD_BIN" --version | awk '{print $2}')"
fi
if [[ -z "$BUILD_VERSION" ]]; then
  BUILD_VERSION="$VERSION"
fi

rm -rf "$OUTPUT_APP"
mkdir -p "$OUTPUT_APP/Contents/MacOS" "$OUTPUT_APP/Contents/Resources"

install -m 755 "$VINDUD_BIN" "$OUTPUT_APP/Contents/MacOS/Vindu"
install -m 755 "$VINDUCTL_BIN" "$OUTPUT_APP/Contents/MacOS/vinductl"
cp "$ROOT_DIR/examples/vindu.toml" "$OUTPUT_APP/Contents/Resources/vindu.toml"

sed -e "s/__VERSION__/${VERSION}/g" \
    -e "s/__BUILD_VERSION__/${BUILD_VERSION}/g" \
    "$ROOT_DIR/packaging/Info.plist.tmpl" > "$OUTPUT_APP/Contents/Info.plist"
plutil -lint "$OUTPUT_APP/Contents/Info.plist" >/dev/null

# Compile AppIcon into Assets.car + AppIcon.icns when full Xcode's actool is
# available; fall back to iconutil for CLT-only local builds.
ICONSET_SRC="$ROOT_DIR/packaging/Assets.xcassets/AppIcon.appiconset"
if xcrun --find actool >/dev/null 2>&1; then
  TMP_PLIST="$(mktemp)"
  trap 'rm -f "$TMP_PLIST"' EXIT
  xcrun actool "$ROOT_DIR/packaging/Assets.xcassets" \
    --compile "$OUTPUT_APP/Contents/Resources" \
    --platform macosx \
    --minimum-deployment-target 15.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$TMP_PLIST" >/dev/null
else
  TMP_ICONSET="$(mktemp -d)/AppIcon.iconset"
  trap 'rm -rf "$(dirname "$TMP_ICONSET")"' EXIT
  mkdir -p "$TMP_ICONSET"
  cp "$ICONSET_SRC"/icon_*.png "$TMP_ICONSET/"
  iconutil -c icns "$TMP_ICONSET" -o "$OUTPUT_APP/Contents/Resources/AppIcon.icns"
fi

# Inside-out code signing with Hardened Runtime (never rely solely on --deep).
SIGN_ARGS=(--force --options runtime --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  SIGN_ARGS+=(--timestamp)
fi

codesign "${SIGN_ARGS[@]}" --identifier dev.yarlson.vindu.vinductl "$OUTPUT_APP/Contents/MacOS/vinductl"
codesign "${SIGN_ARGS[@]}" "$OUTPUT_APP"
codesign --verify --deep --strict --verbose=2 "$OUTPUT_APP"
echo "Packaged and signed $OUTPUT_APP (version $VERSION)"
