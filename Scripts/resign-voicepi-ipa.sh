#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: Scripts/resign-voicepi-ipa.sh [--unsigned-ipa <path>] [--output-ipa <path>] [--project-dir <dir>] [--export-method <development|app-store-connect>] [--signing-identity <identity>]

Resigns an unsigned VoicePi IPA, explicitly preserving App Group entitlements
(group.com.pidal.voicepi.shared) and embedded provisioning profile entitlements
for all 3 bundles:
  - VoicePiApp.app
  - VoicePiKeyboardExtension.appex
  - VoicePiLiveActivityExtension.appex

Options:
  --unsigned-ipa <path>        Input unsigned IPA (default: ios/VoicePiKeyboard/build-artifacts/VoicePiApp-unsigned.ipa)
  --output-ipa <path>          Output resigned IPA (default: VoicePiApp-resigned.ipa)
  --project-dir <dir>          Path to ios/VoicePiKeyboard directory
  --export-method <method>     development (default) | app-store-connect
  --signing-identity <name>    Explicit codesign identity (default: auto-selected for export method)
  -h, --help                   Show this help text

Prerequisites:
  - Valid signing identity in keychain (Apple Development for development,
    Apple Distribution / iPhone Distribution for app-store-connect)
  - Provisioning profiles that include com.apple.security.application-groups
    for com.pidal.voicepi, com.pidal.voicepi.VoicePiKeyboardExtension,
    and com.pidal.voicepi.VoicePiLiveActivityExtension
EOF
}

require_arg() {
  local flag="$1"
  local remaining="$2"
  local value="${3:-}"
  if [[ "$remaining" -lt 2 || -z "$value" ]]; then
    echo "ERROR: $flag requires a value." >&2
    usage >&2
    exit 1
  fi
}

abs_path() {
  local raw="$1"
  if [[ "$raw" = /* ]]; then
    printf '%s\n' "$raw"
  else
    printf '%s/%s\n' "$(pwd)" "$raw"
  fi
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_DIR="$REPO_ROOT/ios/VoicePiKeyboard"
EXPORT_METHOD="development"
SIGNING_IDENTITY=""
UNSIGNED_IPA="${UNSIGNED_IPA:-}"
SIGNED_IPA=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --unsigned-ipa)
      require_arg "$1" "$#" "${2:-}"
      UNSIGNED_IPA="$2"; shift 2 ;;
    --output-ipa)
      require_arg "$1" "$#" "${2:-}"
      SIGNED_IPA="$2"; shift 2 ;;
    --project-dir)
      require_arg "$1" "$#" "${2:-}"
      PROJECT_DIR="$2"; shift 2 ;;
    --export-method)
      require_arg "$1" "$#" "${2:-}"
      EXPORT_METHOD="$2"; shift 2 ;;
    --signing-identity)
      require_arg "$1" "$#" "${2:-}"
      SIGNING_IDENTITY="$2"; shift 2 ;;
    --help|-h)
      usage; exit 0 ;;
    *)
      echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

case "$EXPORT_METHOD" in
  development|app-store-connect) ;;
  *)
    echo "ERROR: Invalid --export-method '$EXPORT_METHOD'. Expected 'development' or 'app-store-connect'." >&2
    exit 1
    ;;
esac

PROJECT_DIR="$(abs_path "$PROJECT_DIR")"
BUILD_DIR="$PROJECT_DIR/build-artifacts"
PROJECT_SPEC="$PROJECT_DIR/project.yml"
PROJECT_FILE="$PROJECT_DIR/VoicePiKeyboard.xcodeproj"
APP_GROUP="group.com.pidal.voicepi.shared"

if [[ -z "$UNSIGNED_IPA" ]]; then
  UNSIGNED_IPA="$BUILD_DIR/VoicePiApp-unsigned.ipa"
else
  UNSIGNED_IPA="$(abs_path "$UNSIGNED_IPA")"
fi

if [[ -z "$SIGNED_IPA" ]]; then
  if [[ "$EXPORT_METHOD" == "development" ]]; then
    SIGNED_IPA="$BUILD_DIR/VoicePiApp-resigned.ipa"
  else
    SIGNED_IPA="$BUILD_DIR/VoicePiApp-resigned-app-store-connect.ipa"
  fi
else
  SIGNED_IPA="$(abs_path "$SIGNED_IPA")"
fi

# ---------------------------------------------------------------------------
# Ensure Xcode project is regenerated from project.yml before checking .xcodeproj
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_SPEC" ]] && command -v xcodegen &>/dev/null; then
  echo "==> Running xcodegen generate in $PROJECT_DIR"
  (
    cd "$PROJECT_DIR"
    xcodegen generate
  )
fi

if [[ ! -d "$PROJECT_FILE" ]]; then
  echo "WARNING: $PROJECT_FILE not present (install xcodegen and run 'xcodegen generate' if rebuilding)." >&2
fi

if [[ ! -f "$UNSIGNED_IPA" ]]; then
  echo "ERROR: Unsigned IPA not found: $UNSIGNED_IPA" >&2
  echo "Build an archive or unsigned IPA first." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Resolve signing identity (matched to --export-method)
# ---------------------------------------------------------------------------
if [[ -z "$SIGNING_IDENTITY" ]]; then
  AVAILABLE_IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -oE '[A-F0-9]{40} ".*"' \
    | grep -oE '"(.*)"' \
    | tr -d '"' || true)

  if [[ "$EXPORT_METHOD" == "app-store-connect" ]]; then
    SIGNING_IDENTITY=$(printf '%s\n' "$AVAILABLE_IDENTITIES" \
      | grep -E '^(Apple Distribution|iPhone Distribution):' \
      | head -1 || true)
    if [[ -z "$SIGNING_IDENTITY" ]]; then
      echo "ERROR: No Apple Distribution / iPhone Distribution identity found in keychain for --export-method app-store-connect." >&2
      echo "Install a Distribution certificate in Xcode or pass --signing-identity explicitly." >&2
      exit 1
    fi
  else
    SIGNING_IDENTITY=$(printf '%s\n' "$AVAILABLE_IDENTITIES" \
      | grep -E '^(Apple Development|iPhone Developer):' \
      | head -1 || true)
    if [[ -z "$SIGNING_IDENTITY" ]]; then
      SIGNING_IDENTITY=$(printf '%s\n' "$AVAILABLE_IDENTITIES" | head -1 || true)
    fi
  fi
fi

if [[ -z "$SIGNING_IDENTITY" ]]; then
  echo "ERROR: No valid code signing identity found in keychain." >&2
  echo "Open Xcode -> Settings -> Accounts -> verify your Apple ID is signed in, or pass --signing-identity." >&2
  exit 1
fi

echo "==> Using signing identity: $SIGNING_IDENTITY ($EXPORT_METHOD)"

# ---------------------------------------------------------------------------
# Entitlement files (all 3 targets)
# ---------------------------------------------------------------------------
APP_ENTITLEMENTS="$PROJECT_DIR/VoicePiApp/VoicePiApp.entitlements"
KEYBOARD_ENTITLEMENTS="$PROJECT_DIR/VoicePiKeyboardExtension/VoicePiKeyboardExtension.entitlements"
LIVE_ACTIVITY_ENTITLEMENTS="$PROJECT_DIR/VoicePiLiveActivityExtension/VoicePiLiveActivityExtension.entitlements"

for ent_file in "$APP_ENTITLEMENTS" "$KEYBOARD_ENTITLEMENTS" "$LIVE_ACTIVITY_ENTITLEMENTS"; do
  if [[ ! -f "$ent_file" ]]; then
    echo "ERROR: Entitlements file not found: $ent_file" >&2
    exit 1
  fi
done

# ---------------------------------------------------------------------------
# Unpack unsigned IPA
# ---------------------------------------------------------------------------
WORK_DIR="$(mktemp -d /tmp/voicepi-resign-work.XXXXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "==> Unpacking unsigned IPA: $UNSIGNED_IPA"
unzip -qo "$UNSIGNED_IPA" -d "$WORK_DIR"

APP_PATH="$WORK_DIR/Payload/VoicePiApp.app"
KEYBOARD_APPEX_PATH="$APP_PATH/PlugIns/VoicePiKeyboardExtension.appex"
LIVE_ACTIVITY_APPEX_PATH="$APP_PATH/PlugIns/VoicePiLiveActivityExtension.appex"

for bundle_path in "$APP_PATH" "$KEYBOARD_APPEX_PATH" "$LIVE_ACTIVITY_APPEX_PATH"; do
  if [[ ! -d "$bundle_path" ]]; then
    echo "ERROR: Required bundle not found in IPA Payload: $bundle_path" >&2
    exit 1
  fi
done

# ---------------------------------------------------------------------------
# Merge embedded.mobileprovision entitlements (preserving app/team IDs) + App Group
# ---------------------------------------------------------------------------
build_merged_entitlements() {
  local bundle_path="$1"
  local source_entitlements="$2"
  local output_plist="$3"
  local bundle_name
  bundle_name="$(basename "$bundle_path")"
  local mobileprovision="$bundle_path/embedded.mobileprovision"

  if [[ -f "$mobileprovision" ]]; then
    local decoded_profile="$WORK_DIR/profile-${bundle_name}.plist"
    if security cms -D -i "$mobileprovision" > "$decoded_profile" 2>/dev/null \
      && plutil -extract Entitlements xml1 -o "$output_plist" "$decoded_profile" 2>/dev/null; then
      if ! /usr/libexec/PlistBuddy -c "Print :com.apple.security.application-groups" "$output_plist" >/dev/null 2>&1; then
        /usr/libexec/PlistBuddy -c "Add :com.apple.security.application-groups array" "$output_plist"
      fi
      if ! plutil -p "$output_plist" | grep -q "$APP_GROUP"; then
        /usr/libexec/PlistBuddy -c "Add :com.apple.security.application-groups: string $APP_GROUP" "$output_plist"
      fi
      echo "  ℹ️  Merged embedded.mobileprovision entitlements + $APP_GROUP for $bundle_name"
      return 0
    fi
  fi

  echo "  ⚠️  No embedded.mobileprovision in $bundle_name; using source .entitlements (for App Store / device install prefer Scripts/build-voicepi-ios-signed-ipa.sh)"
  cp "$source_entitlements" "$output_plist"
}

MERGED_KEYBOARD_ENTITLEMENTS="$WORK_DIR/entitlements-keyboard.plist"
MERGED_LIVE_ACTIVITY_ENTITLEMENTS="$WORK_DIR/entitlements-liveactivity.plist"
MERGED_APP_ENTITLEMENTS="$WORK_DIR/entitlements-app.plist"

echo ""
echo "=== Preparing entitlements ==="
build_merged_entitlements "$KEYBOARD_APPEX_PATH" "$KEYBOARD_ENTITLEMENTS" "$MERGED_KEYBOARD_ENTITLEMENTS"
build_merged_entitlements "$LIVE_ACTIVITY_APPEX_PATH" "$LIVE_ACTIVITY_ENTITLEMENTS" "$MERGED_LIVE_ACTIVITY_ENTITLEMENTS"
build_merged_entitlements "$APP_PATH" "$APP_ENTITLEMENTS" "$MERGED_APP_ENTITLEMENTS"

# ---------------------------------------------------------------------------
# Pre-sign entitlement check
# ---------------------------------------------------------------------------
echo ""
echo "=== Pre-sign entitlement check ==="

check_entitlement() {
  local target="$1" label="$2"
  echo "$label:"
  if codesign -d --entitlements :- "$target" 2>/dev/null | grep -q "$APP_GROUP"; then
    echo "  ✅ App Group already present (embedded in binary)"
  else
    echo "  ⚠️  App Group not embedded in binary — will be applied during signing"
  fi
}

check_entitlement "$APP_PATH" "VoicePiApp.app"
check_entitlement "$KEYBOARD_APPEX_PATH" "VoicePiKeyboardExtension.appex"
check_entitlement "$LIVE_ACTIVITY_APPEX_PATH" "VoicePiLiveActivityExtension.appex"

CODESIGN_TIMESTAMP_ARGS=(--timestamp=none)
if [[ "$EXPORT_METHOD" == "app-store-connect" ]]; then
  CODESIGN_TIMESTAMP_ARGS=(--timestamp)
fi

# ---------------------------------------------------------------------------
# Step 1: Sign inner app extensions FIRST (bottom-up sealing)
# ---------------------------------------------------------------------------
echo ""
echo "=== Step 1: Signing VoicePiKeyboardExtension.appex ==="
codesign -f -s "$SIGNING_IDENTITY" \
  --entitlements "$MERGED_KEYBOARD_ENTITLEMENTS" \
  "${CODESIGN_TIMESTAMP_ARGS[@]}" \
  "$KEYBOARD_APPEX_PATH"
echo "  ✅ VoicePiKeyboardExtension.appex signed"

echo ""
echo "=== Step 2: Signing VoicePiLiveActivityExtension.appex ==="
codesign -f -s "$SIGNING_IDENTITY" \
  --entitlements "$MERGED_LIVE_ACTIVITY_ENTITLEMENTS" \
  "${CODESIGN_TIMESTAMP_ARGS[@]}" \
  "$LIVE_ACTIVITY_APPEX_PATH"
echo "  ✅ VoicePiLiveActivityExtension.appex signed"

# ---------------------------------------------------------------------------
# Step 3: Sign embedded frameworks/dylibs (if any exist)
# ---------------------------------------------------------------------------
if [[ -d "$APP_PATH/Frameworks" ]]; then
  echo ""
  echo "=== Step 3: Signing embedded frameworks/dylibs ==="
  while IFS= read -r -d '' fw; do
    codesign -f -s "$SIGNING_IDENTITY" "${CODESIGN_TIMESTAMP_ARGS[@]}" "$fw"
    echo "  ✅ Signed $(basename "$fw")"
  done < <(find "$APP_PATH/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) -print0)
fi

# ---------------------------------------------------------------------------
# Step 4: Sign main host app LAST
# ---------------------------------------------------------------------------
echo ""
echo "=== Step 4: Signing VoicePiApp.app ==="
codesign -f -s "$SIGNING_IDENTITY" \
  --entitlements "$MERGED_APP_ENTITLEMENTS" \
  "${CODESIGN_TIMESTAMP_ARGS[@]}" \
  "$APP_PATH"
echo "  ✅ VoicePiApp.app signed"

# ---------------------------------------------------------------------------
# Step 5: Post-sign entitlement verification across all 3 bundles
# ---------------------------------------------------------------------------
echo ""
echo "=== Step 5: Post-sign entitlement verification ==="

verify_entitlement() {
  local target="$1" label="$2"
  echo "$label:"
  local entitlements
  if ! entitlements=$(codesign -d --entitlements :- "$target" 2>/dev/null); then
    echo "  ❌ Failed to read entitlements from $label" >&2
    return 1
  fi
  if echo "$entitlements" | grep -q "$APP_GROUP"; then
    echo "  ✅ App Group confirmed ($APP_GROUP)"
    echo "$entitlements" | grep -A3 "application-groups" | sed 's/^/  /'
    return 0
  else
    echo "  ❌ App Group MISSING ($APP_GROUP)" >&2
    return 1
  fi
}

APP_OK=true
KEYBOARD_OK=true
LIVE_ACTIVITY_OK=true

verify_entitlement "$KEYBOARD_APPEX_PATH" "VoicePiKeyboardExtension.appex" || KEYBOARD_OK=false
verify_entitlement "$LIVE_ACTIVITY_APPEX_PATH" "VoicePiLiveActivityExtension.appex" || LIVE_ACTIVITY_OK=false
verify_entitlement "$APP_PATH" "VoicePiApp.app" || APP_OK=false

# ---------------------------------------------------------------------------
# Step 6: Repack signed IPA (using canonicalized absolute output path)
# ---------------------------------------------------------------------------
echo ""
echo "=== Step 6: Repacking signed IPA ==="

mkdir -p "$(dirname "$SIGNED_IPA")"
SIGNED_IPA="$(cd "$(dirname "$SIGNED_IPA")" && pwd)/$(basename "$SIGNED_IPA")"
rm -f "$SIGNED_IPA"
(
  cd "$WORK_DIR"
  zip -qry "$SIGNED_IPA" Payload
)

echo "  ✅ Signed IPA: $SIGNED_IPA"

echo ""
echo "============================================"
echo "Signed IPA: $SIGNED_IPA"
echo "============================================"

if $APP_OK && $KEYBOARD_OK && $LIVE_ACTIVITY_OK; then
  echo ""
  echo "✅ All 3 bundles verified with $APP_GROUP."
  exit 0
else
  echo "" >&2
  echo "❌ ERROR: App Group entitlement verification failed for one or more bundles." >&2
  exit 1
fi
