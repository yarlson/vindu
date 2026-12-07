#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH=""
OUTPUT_DMG=""
SIGN_IDENTITY=""
DMGBUILD_BIN="${DMGBUILD_BIN:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app)
      APP_PATH="$2"
      shift 2
      ;;
    --output)
      OUTPUT_DMG="$2"
      shift 2
      ;;
    --sign-identity)
      SIGN_IDENTITY="$2"
      shift 2
      ;;
    --dmgbuild)
      DMGBUILD_BIN="$2"
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$APP_PATH" || -z "$OUTPUT_DMG" ]]; then
  echo "usage: $0 --app <Vindu.app> --output <Vindu.dmg> [--sign-identity <id>] [--dmgbuild <bin>]" >&2
  exit 2
fi

if [[ -z "$DMGBUILD_BIN" ]]; then
  if command -v dmgbuild >/dev/null 2>&1; then
    DMGBUILD_BIN="$(command -v dmgbuild)"
  elif [[ -x "$ROOT_DIR/.build/dmgbuild-venv/bin/dmgbuild" ]]; then
    DMGBUILD_BIN="$ROOT_DIR/.build/dmgbuild-venv/bin/dmgbuild"
  fi
fi

mkdir -p "$(dirname "$OUTPUT_DMG")"
rm -f "$OUTPUT_DMG"

if [[ -n "$DMGBUILD_BIN" ]]; then
  "$DMGBUILD_BIN" \
    -s "$ROOT_DIR/packaging/dmg/settings.py" \
    -D "app=$APP_PATH" \
    -D "background=$ROOT_DIR/packaging/dmg/bg.png" \
    "Vindu" \
    "$OUTPUT_DMG"
else
  echo "dmgbuild not found; install it with 'python3 -m venv .build/dmgbuild-venv && .build/dmgbuild-venv/bin/pip install dmgbuild'" >&2
  exit 1
fi

if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$OUTPUT_DMG"
  codesign --verify --verbose=2 "$OUTPUT_DMG"
fi

hdiutil verify "$OUTPUT_DMG" >/dev/null
echo "Built verified styled DMG at $OUTPUT_DMG"
