#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

mkdir -p "$TMP_DIR/Scripts" "$TMP_DIR/dist/release" "$TMP_DIR/bin"

cp "$ROOT_DIR/Scripts/prepare_release.sh" "$TMP_DIR/Scripts/prepare_release.sh"
chmod +x "$TMP_DIR/Scripts/prepare_release.sh"

cat > "$TMP_DIR/Package.swift" <<'EOF'
// test fixture
EOF

cat > "$TMP_DIR/Makefile" <<'EOF'
package:
	@true
EOF

cat > "$TMP_DIR/Scripts/package_zip.sh" <<'EOF'
#!/bin/sh
set -eu
mkdir -p dist/release
printf 'zip-contents' > dist/release/VoicePi-1.2.3.zip
EOF
chmod +x "$TMP_DIR/Scripts/package_zip.sh"

OUTPUT_FILE="$TMP_DIR/release.outputs"
(
  cd "$TMP_DIR"
  unset TAG_NAME RELEASE_URL VERSION SHA256 ASSET_PATH ASSET_NAME APP_NAME
  GITHUB_REPOSITORY="pi-dal/VoicePi" \
  GITHUB_OUTPUT="$OUTPUT_FILE" \
  PACKAGE_BUILD_VERSION="42" \
  ./Scripts/prepare_release.sh v1.2.3 >/dev/null
)

EXPECTED_SHA=$(printf 'zip-contents' | shasum -a 256 | awk '{print $1}')

grep -q '^tag_name=v1.2.3$' "$OUTPUT_FILE"
grep -q '^version=1.2.3$' "$OUTPUT_FILE"
grep -q '^asset_path=dist/release/VoicePi-1.2.3.zip$' "$OUTPUT_FILE"
grep -q '^asset_name=VoicePi-1.2.3.zip$' "$OUTPUT_FILE"
grep -q "^sha256=$EXPECTED_SHA\$" "$OUTPUT_FILE"
grep -q '^release_url=https://github.com/pi-dal/VoicePi/releases/download/v1.2.3/VoicePi-1.2.3.zip$' "$OUTPUT_FILE"
grep -q '^package_build_version=42$' "$OUTPUT_FILE"
[ ! -d "$TMP_DIR/Casks" ]

# Epoch-semver validation (added after agent-text audit: plain-counter version
# handling was a recurring failure mode in the ablation eval).
INVALID_TMP=$(mktemp -d)
trap 'rm -rf "$TMP_DIR" "$INVALID_TMP"' EXIT INT TERM
mkdir -p "$INVALID_TMP/Scripts"
cp "$ROOT_DIR/Scripts/prepare_release.sh" "$INVALID_TMP/Scripts/prepare_release.sh"
printf '// fixture\n' > "$INVALID_TMP/Package.swift"
printf 'package:\n\t@true\n' > "$INVALID_TMP/Makefile"

reject_version() {
  if (cd "$INVALID_TMP" && ./Scripts/prepare_release.sh "$1" >/dev/null 2>&1); then
    echo "error: prepare_release.sh accepted invalid tag $1" >&2
    exit 1
  fi
}
reject_version "1.2.3"      # missing v prefix
reject_version "v1.2"       # two components
reject_version "v1.2.3.4"   # four components
reject_version "v1.02.3"    # leading zero
reject_version "vabc"       # non-numeric

# Epoch boundary crossing warns but is not blocked
EPOCH_OUT=$(cd "$INVALID_TMP" && ./Scripts/prepare_release.sh v1000.0.0 2>&1 >/dev/null || true)
echo "$EPOCH_OUT" | grep -qi "epoch" || {
  echo "error: no epoch warning for v1000.0.0: $EPOCH_OUT" >&2
  exit 1
}
