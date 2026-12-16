#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: Scripts/verify-voicepi-entitlements.sh --ipa <path>

Verify that a signed IPA preserves App Group entitlements (group.com.pidal.voicepi.shared)
across all 3 VoicePi iOS bundles:
  - VoicePiApp.app
  - VoicePiKeyboardExtension.appex
  - VoicePiLiveActivityExtension.appex

This script does NOT resign anything — it only inspects the signed IPA payload
and reports whether the distribution path supports shared config, IPC, lexicon,
and Live Activity coordination.

Exit codes:
  0 — all 3 bundles have group.com.pidal.voicepi.shared
  1 — one or more bundles are missing the App Group entitlement
  2 — usage, missing IPA, or missing bundle in IPA Payload
EOF
}

IPA_PATH=""

require_arg() {
  local flag="$1"
  local remaining="$2"
  local value="${3:-}"
  if [[ "$remaining" -lt 2 || -z "$value" ]]; then
    echo "ERROR: $flag requires a value." >&2
    usage >&2
    exit 2
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ipa)
      require_arg "$1" "$#" "${2:-}"
      IPA_PATH="$2"; shift 2 ;;
    --help|-h)
      usage; exit 0 ;;
    *)
      echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$IPA_PATH" ]]; then
  echo "ERROR: --ipa <path> is required." >&2
  usage >&2
  exit 2
fi

if [[ ! -f "$IPA_PATH" ]]; then
  echo "ERROR: IPA not found: $IPA_PATH" >&2
  exit 2
fi

WORK_DIR="$(mktemp -d /tmp/voicepi-entitlement-check.XXXXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT

# ---------------------------------------------------------------------------
# Unpack
# ---------------------------------------------------------------------------
echo "==> Unpacking $IPA_PATH"
unzip -qo "$IPA_PATH" -d "$WORK_DIR"

APP_PATH="$WORK_DIR/Payload/VoicePiApp.app"
KEYBOARD_APPEX_PATH="$APP_PATH/PlugIns/VoicePiKeyboardExtension.appex"
LIVE_ACTIVITY_APPEX_PATH="$APP_PATH/PlugIns/VoicePiLiveActivityExtension.appex"

if [[ ! -d "$APP_PATH" ]]; then
  echo "ERROR: VoicePiApp.app not found in IPA Payload" >&2
  exit 2
fi

if [[ ! -d "$KEYBOARD_APPEX_PATH" ]]; then
  echo "ERROR: VoicePiKeyboardExtension.appex not found in IPA Payload" >&2
  exit 2
fi

if [[ ! -d "$LIVE_ACTIVITY_APPEX_PATH" ]]; then
  echo "ERROR: VoicePiLiveActivityExtension.appex not found in IPA Payload" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Verify all 3 bundles
# ---------------------------------------------------------------------------
APP_GROUP="group.com.pidal.voicepi.shared"

check_entitlement() {
  local target="$1"
  local label="$2"

  echo ""
  echo "=== $label ==="
  echo "  Path: $target"

  local entitlements
  if ! entitlements=$(codesign -d --entitlements :- "$target" 2>/dev/null); then
    echo "  FAILED to read entitlements (binary may not be signed)"
    return 1
  fi

  if echo "$entitlements" | grep -q "$APP_GROUP"; then
    echo "  App Group present: $APP_GROUP"
    echo ""
    echo "$entitlements" | grep -A3 "application-groups" | sed 's/^/  /'
    return 0
  else
    echo "  App Group MISSING: $APP_GROUP"
    echo ""
    echo "  Full entitlements:"
    echo "$entitlements" | sed 's/^/  /'
    return 1
  fi
}

APP_OK=true
KEYBOARD_OK=true
LIVE_ACTIVITY_OK=true

check_entitlement "$APP_PATH" "VoicePiApp.app" || APP_OK=false
check_entitlement "$KEYBOARD_APPEX_PATH" "VoicePiKeyboardExtension.appex" || KEYBOARD_OK=false
check_entitlement "$LIVE_ACTIVITY_APPEX_PATH" "VoicePiLiveActivityExtension.appex" || LIVE_ACTIVITY_OK=false

# ---------------------------------------------------------------------------
# Verdict
# ---------------------------------------------------------------------------
echo ""
echo "============================================"
echo "VERDICT"
echo "============================================"
echo ""

if $APP_OK && $KEYBOARD_OK && $LIVE_ACTIVITY_OK; then
  echo "ALL 3 bundles have $APP_GROUP:"
  echo "  - VoicePiApp.app"
  echo "  - VoicePiKeyboardExtension.appex"
  echo "  - VoicePiLiveActivityExtension.appex"
  echo ""
  echo "This IPA is compatible with VoicePi's shared-config, Darwin IPC, and Live Activity architecture."
  exit 0
else
  echo "ONE OR MORE bundles are missing $APP_GROUP:"
  echo ""
  if ! $APP_OK; then
    echo "  - VoicePiApp.app lacks App Group (cannot write shared config or IPC snapshots)."
  fi
  if ! $KEYBOARD_OK; then
    echo "  - VoicePiKeyboardExtension.appex lacks App Group (cannot read shared config, lexicon, or IPC)."
  fi
  if ! $LIVE_ACTIVITY_OK; then
    echo "  - VoicePiLiveActivityExtension.appex lacks App Group (ControlWidget / Live Activity cannot sync session state)."
  fi
  echo ""
  echo "Use Scripts/build-voicepi-ios-signed-ipa.sh (--export-method development|app-store-connect)"
  echo "or Xcode automatic signing with App Groups enabled for all 3 bundle IDs:"
  echo "  - com.pidal.voicepi"
  echo "  - com.pidal.voicepi.VoicePiKeyboardExtension"
  echo "  - com.pidal.voicepi.VoicePiLiveActivityExtension"
  exit 1
fi
