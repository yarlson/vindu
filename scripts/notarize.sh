#!/usr/bin/env bash
set -euo pipefail

DMG_PATH=""
KEY_PATH=""
KEY_ID=""
ISSUER_ID=""
KEYCHAIN_PROFILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dmg)
      DMG_PATH="$2"
      shift 2
      ;;
    --key)
      KEY_PATH="$2"
      shift 2
      ;;
    --key-id)
      KEY_ID="$2"
      shift 2
      ;;
    --issuer)
      ISSUER_ID="$2"
      shift 2
      ;;
    --keychain-profile)
      KEYCHAIN_PROFILE="$2"
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$DMG_PATH" ]]; then
  echo "usage: $0 --dmg <Vindu.dmg> (--key <p8> --key-id <id> --issuer <uuid> | --keychain-profile <name>)" >&2
  exit 2
fi

if [[ -n "$KEYCHAIN_PROFILE" ]]; then
  xcrun notarytool submit "$DMG_PATH" \
    --keychain-profile "$KEYCHAIN_PROFILE" \
    --wait
elif [[ -n "$KEY_PATH" && -n "$KEY_ID" && -n "$ISSUER_ID" ]]; then
  xcrun notarytool submit "$DMG_PATH" \
    --key "$KEY_PATH" \
    --key-id "$KEY_ID" \
    --issuer "$ISSUER_ID" \
    --wait
else
  echo "provide either --keychain-profile or --key/--key-id/--issuer" >&2
  exit 2
fi

xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"
spctl --assess --type open --context context:primary-signature --verbose=4 "$DMG_PATH"
echo "Notarized and stapled $DMG_PATH"
