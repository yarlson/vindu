#!/usr/bin/env bash
set -euo pipefail

TARGET_PATH=""
TARGET_KIND=""
KEY_PATH=""
KEY_ID=""
ISSUER_ID=""
KEYCHAIN_PROFILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dmg)
      TARGET_PATH="$2"
      TARGET_KIND="dmg"
      shift 2
      ;;
    --app)
      TARGET_PATH="$2"
      TARGET_KIND="app"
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

if [[ -z "$TARGET_PATH" || -z "$TARGET_KIND" ]]; then
  echo "usage: $0 (--dmg <Vindu.dmg> | --app <Vindu.app>) (--key <p8> --key-id <id> --issuer <uuid> | --keychain-profile <name>)" >&2
  exit 2
fi

AUTH_ARGS=()
if [[ -n "$KEYCHAIN_PROFILE" ]]; then
  AUTH_ARGS=(--keychain-profile "$KEYCHAIN_PROFILE")
elif [[ -n "$KEY_PATH" && -n "$KEY_ID" && -n "$ISSUER_ID" ]]; then
  AUTH_ARGS=(--key "$KEY_PATH" --key-id "$KEY_ID" --issuer "$ISSUER_ID")
else
  echo "provide either --keychain-profile or --key/--key-id/--issuer" >&2
  exit 2
fi

SUBMIT_FILE="$TARGET_PATH"
TMP_ZIP=""
if [[ "$TARGET_KIND" == "app" ]]; then
  TMP_ZIP="$(mktemp -u "${TMPDIR:-/tmp}/vindu-notarize-XXXXXX.zip")"
  trap 'rm -f "$TMP_ZIP"' EXIT
  ditto -c -k --keepParent "$TARGET_PATH" "$TMP_ZIP"
  SUBMIT_FILE="$TMP_ZIP"
fi

RESULT_JSON="$(xcrun notarytool submit "$SUBMIT_FILE" "${AUTH_ARGS[@]}" --wait --output-format json)"
SUBMISSION_ID="$(printf '%s' "$RESULT_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))')"
SUBMISSION_STATUS="$(printf '%s' "$RESULT_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("status",""))')"

if [[ "$SUBMISSION_STATUS" != "Accepted" ]]; then
  echo "Notarization failed (status=${SUBMISSION_STATUS:-unknown}, id=${SUBMISSION_ID:-unknown})" >&2
  if [[ -n "$SUBMISSION_ID" ]]; then
    xcrun notarytool log "$SUBMISSION_ID" "${AUTH_ARGS[@]}" >&2 || true
  fi
  exit 1
fi

xcrun stapler staple "$TARGET_PATH"
xcrun stapler validate "$TARGET_PATH"
if [[ "$TARGET_KIND" == "dmg" ]]; then
  spctl --assess --type open --context context:primary-signature --verbose=4 "$TARGET_PATH"
else
  spctl --assess --type execute --verbose=4 "$TARGET_PATH"
fi
echo "Notarized and stapled $TARGET_PATH (id=$SUBMISSION_ID)"
