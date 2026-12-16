#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

mkdir -p "$TMP_DIR/Scripts" "$TMP_DIR/Tests" "$TMP_DIR/bin"

cp "$ROOT_DIR/Scripts/test.sh" "$TMP_DIR/Scripts/test.sh"
cp "$ROOT_DIR/Scripts/check_source_structure.sh" "$TMP_DIR/Scripts/check_source_structure.sh"
cp "$ROOT_DIR/Scripts/check_shell_scripts.sh" "$TMP_DIR/Scripts/check_shell_scripts.sh"
chmod +x "$TMP_DIR/Scripts/test.sh"

mkdir -p \
  "$TMP_DIR/Sources/VoicePi/Core" \
  "$TMP_DIR/Sources/VoicePi/AppIcon.appiconset" \
  "$TMP_DIR/Sources/VoicePi/PromptLibrary"
touch "$TMP_DIR/Sources/VoicePi/Info.plist"

cat > "$TMP_DIR/Package.swift" <<'EOF'
// test fixture
EOF

cat > "$TMP_DIR/Makefile" <<'EOF'
test:
	@true
EOF

cat > "$TMP_DIR/Tests/noop_test.sh" <<'EOF'
#!/bin/sh
set -eu
exit 0
EOF
chmod +x "$TMP_DIR/Tests/noop_test.sh"

cat > "$TMP_DIR/bin/swift" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$*" > .swift-test-args
exit 0
EOF
chmod +x "$TMP_DIR/bin/swift"

(
  cd "$TMP_DIR"
  PATH="$TMP_DIR/bin:$PATH" \
  CI=true \
  ./Scripts/test.sh >/dev/null
)

grep -q -- '^test$' "$TMP_DIR/.swift-test-args"
if grep -q -- '--skip' "$TMP_DIR/.swift-test-args"; then
  echo "expected Scripts/test.sh to run the full Swift test suite in CI mode" >&2
  exit 1
fi
