#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: Scripts/build-voicepi-ios-signed-ipa.sh [--team-id <id>] [--project-dir <dir>] [--export-method <development|app-store-connect>] [--clean]

Produces a properly signed IPA suitable for real device testing (development)
or TestFlight / App Store Connect distribution (app-store-connect).

Requirements:
  - xcodegen installed (brew install xcodegen)
  - Apple Developer account with valid signing certificate / provisioning profiles
  - Xcode with the certificate installed in the keychain
  - App Group capability (group.com.pidal.voicepi.shared) enabled for all 3 targets:
      * com.pidal.voicepi
      * com.pidal.voicepi.VoicePiKeyboardExtension
      * com.pidal.voicepi.VoicePiLiveActivityExtension

Options:
  --team-id <id>               Apple Developer Team ID (or set DEVELOPMENT_TEAM env var)
  --project-dir <dir>          Path to ios/VoicePiKeyboard directory
  --export-method <method>     development (default) | app-store-connect
  --clean                      Remove previous archive, IPA, and ExportOptions.plist first
  -h, --help                   Show this help text

Artifacts:
  - VoicePiApp.xcarchive                    (properly signed archive)
  - VoicePiApp-signed.ipa                   (for --export-method development)
  - VoicePiApp-app-store-connect.ipa        (for --export-method app-store-connect)
  - ExportOptions.plist                     (generated in build-artifacts dir)
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_DIR="$REPO_ROOT/ios/VoicePiKeyboard"
TEAM_ID="${DEVELOPMENT_TEAM:-}"
EXPORT_METHOD="development"
CLEAN=0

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

while [[ $# -gt 0 ]]; do
  case "$1" in
    --team-id)
      require_arg "$1" "$#" "${2:-}"
      TEAM_ID="$2"; shift 2 ;;
    --project-dir)
      require_arg "$1" "$#" "${2:-}"
      PROJECT_DIR="$2"; shift 2 ;;
    --export-method)
      require_arg "$1" "$#" "${2:-}"
      EXPORT_METHOD="$2"; shift 2 ;;
    --clean)
      CLEAN=1; shift ;;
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

# ---------------------------------------------------------------------------
# Resolve Team ID
# ---------------------------------------------------------------------------
if [[ -z "$TEAM_ID" ]]; then
  TEAM_ID=$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -oE '\([A-Z0-9]{10}\)' \
    | head -1 \
    | tr -d '()' || true)

  if [[ -z "$TEAM_ID" ]]; then
    echo "ERROR: Could not determine Team ID. Pass --team-id <id> or set DEVELOPMENT_TEAM." >&2
    echo "Hint: find it in https://developer.apple.com/account under Membership." >&2
    exit 1
  fi

  echo "==> Auto-detected Team ID: $TEAM_ID"
fi

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
PROJECT_SPEC="$PROJECT_DIR/project.yml"
PROJECT_FILE="$PROJECT_DIR/VoicePiKeyboard.xcodeproj"
BUILD_DIR="$PROJECT_DIR/build-artifacts"
ARCHIVE_PATH="$BUILD_DIR/VoicePiApp.xcarchive"
EXPORT_OPTIONS_PLIST="$BUILD_DIR/ExportOptions.plist"
SCHEME="VoicePiApp"
APP_GROUP="group.com.pidal.voicepi.shared"

if [[ "$EXPORT_METHOD" == "development" ]]; then
  SIGNED_IPA_PATH="$BUILD_DIR/VoicePiApp-signed.ipa"
else
  SIGNED_IPA_PATH="$BUILD_DIR/VoicePiApp-app-store-connect.ipa"
fi

if [[ ! -f "$PROJECT_SPEC" ]]; then
  echo "ERROR: project.yml not found: $PROJECT_SPEC" >&2
  exit 1
fi

mkdir -p "$BUILD_DIR"

if [[ "$CLEAN" -eq 1 ]]; then
  rm -rf "$ARCHIVE_PATH" "$SIGNED_IPA_PATH" "$EXPORT_OPTIONS_PLIST"
fi

# ---------------------------------------------------------------------------
# 0. Regenerate project from project.yml BEFORE checking for .xcodeproj
# ---------------------------------------------------------------------------
echo "==> Running xcodegen generate in $PROJECT_DIR"

if ! command -v xcodegen &>/dev/null; then
  echo "ERROR: xcodegen not found. Install via: brew install xcodegen" >&2
  exit 1
fi

(
  cd "$PROJECT_DIR"
  xcodegen generate
)

if [[ ! -d "$PROJECT_FILE" ]]; then
  echo "ERROR: xcodegen generate did not produce $PROJECT_FILE" >&2
  exit 1
fi

echo "==> Project regenerated from project.yml"

# ---------------------------------------------------------------------------
# 1. Generate ExportOptions.plist
# ---------------------------------------------------------------------------
echo "==> Writing ExportOptions.plist ($EXPORT_METHOD)"

if [[ "$EXPORT_METHOD" == "app-store-connect" ]]; then
  cat > "$EXPORT_OPTIONS_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store-connect</string>
    <key>destination</key>
    <string>export</string>
    <key>teamID</key>
    <string>${TEAM_ID}</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>stripSwiftSymbols</key>
    <true/>
    <key>uploadSymbols</key>
    <true/>
</dict>
</plist>
PLIST
else
  cat > "$EXPORT_OPTIONS_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>development</string>
    <key>teamID</key>
    <string>${TEAM_ID}</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>stripSwiftSymbols</key>
    <true/>
    <key>uploadSymbols</key>
    <false/>
</dict>
</plist>
PLIST
fi

# ---------------------------------------------------------------------------
# 2. Archive (with code signing allowed)
# ---------------------------------------------------------------------------
echo "==> Archiving $SCHEME (signed, Release, method=$EXPORT_METHOD)"

xcodebuild \
  -project "$PROJECT_FILE" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE_PATH" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  -allowProvisioningUpdates \
  archive

if [[ ! -d "$ARCHIVE_PATH" ]]; then
  echo "ERROR: Archive not produced at $ARCHIVE_PATH" >&2
  exit 1
fi

echo "==> Archive created: $ARCHIVE_PATH"

# ---------------------------------------------------------------------------
# 3. Export signed IPA
# ---------------------------------------------------------------------------
echo "==> Exporting signed IPA ($EXPORT_METHOD)"

EXPORT_DIR="$BUILD_DIR/export-$EXPORT_METHOD"
rm -rf "$EXPORT_DIR"
mkdir -p "$EXPORT_DIR"

xcodebuild \
  -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$EXPORT_OPTIONS_PLIST" \
  -exportPath "$EXPORT_DIR" \
  -allowProvisioningUpdates

EXPORTED_IPA="$EXPORT_DIR/$SCHEME.ipa"
if [[ -f "$EXPORTED_IPA" ]]; then
  mv "$EXPORTED_IPA" "$SIGNED_IPA_PATH"
else
  FOUND=$(find "$EXPORT_DIR" -maxdepth 1 -name "*.ipa" | head -1 || true)
  if [[ -n "$FOUND" ]]; then
    mv "$FOUND" "$SIGNED_IPA_PATH"
  else
    echo "ERROR: Could not locate exported IPA in $EXPORT_DIR" >&2
    exit 1
  fi
fi

rm -rf "$EXPORT_DIR"
echo "==> Signed IPA: $SIGNED_IPA_PATH"

# ---------------------------------------------------------------------------
# 4. Entitlement verification across all 3 bundles
# ---------------------------------------------------------------------------
echo ""
echo "==> Verifying App Group ($APP_GROUP) entitlements on all 3 bundles"

TMP_DIR="$(mktemp -d /tmp/voicepi-signed-check.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT
unzip -qo "$SIGNED_IPA_PATH" -d "$TMP_DIR"

check_app_group() {
  local target="$1"
  local label="$2"
  echo ""
  echo "--- $label ---"
  if [[ ! -d "$target" ]]; then
    echo "  ❌ Bundle missing from IPA Payload: $target" >&2
    return 1
  fi
  local entitlements
  if ! entitlements=$(codesign -d --entitlements :- "$target" 2>/dev/null); then
    echo "  ❌ Failed to read entitlements from $label" >&2
    return 1
  fi
  if echo "$entitlements" | grep -q "$APP_GROUP"; then
    echo "  ✅ App Group entitlement present ($APP_GROUP)"
    echo "$entitlements" | grep -A3 "application-groups" | sed 's/^/  /'
    return 0
  else
    echo "  ❌ App Group entitlement MISSING ($APP_GROUP)" >&2
    return 1
  fi
}

VERIFY_OK=true
check_app_group "$TMP_DIR/Payload/VoicePiApp.app" "VoicePiApp.app" || VERIFY_OK=false
check_app_group "$TMP_DIR/Payload/VoicePiApp.app/PlugIns/VoicePiKeyboardExtension.appex" "VoicePiKeyboardExtension.appex" || VERIFY_OK=false
check_app_group "$TMP_DIR/Payload/VoicePiApp.app/PlugIns/VoicePiLiveActivityExtension.appex" "VoicePiLiveActivityExtension.appex" || VERIFY_OK=false

if ! $VERIFY_OK; then
  echo "" >&2
  echo "ERROR: Entitlement verification failed for one or more bundles." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "============================================"
echo "Artifacts ($EXPORT_METHOD):"
echo "  Archive:    $ARCHIVE_PATH"
echo "  Signed IPA: $SIGNED_IPA_PATH"
echo "  Options:    $EXPORT_OPTIONS_PLIST"
echo "============================================"
echo ""
if [[ "$EXPORT_METHOD" == "app-store-connect" ]]; then
  echo "Upload to TestFlight / App Store Connect:"
  echo "  xcrun altool --upload-app -f $SIGNED_IPA_PATH -t ios --apiKey <KEY_ID> --apiIssuer <ISSUER_ID>"
  echo "  (or open in Transporter / upload with asc)"
else
  echo "Install on device via Xcode:"
  echo "  xcrun devicectl device install app --device <UDID> $SIGNED_IPA_PATH"
  echo ""
  echo "Or drag $SIGNED_IPA_PATH onto the device in Xcode's Devices window."
fi
