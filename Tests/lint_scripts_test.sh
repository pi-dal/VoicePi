#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)

# The repository test entrypoint must run the structural and shell-script
# linters so repository rules are enforced mechanically instead of only
# being documented in prose.
grep -q 'check_source_structure\.sh' "$ROOT_DIR/Scripts/test.sh" || {
  echo "error: Scripts/test.sh must run Scripts/check_source_structure.sh" >&2
  exit 1
}

grep -q 'check_shell_scripts\.sh' "$ROOT_DIR/Scripts/test.sh" || {
  echo "error: Scripts/test.sh must run Scripts/check_shell_scripts.sh" >&2
  exit 1
}

# The linters themselves must pass on the real repository tree.
sh "$ROOT_DIR/Scripts/check_source_structure.sh" >/dev/null || {
  echo "error: check_source_structure.sh fails on the current tree" >&2
  exit 1
}

sh "$ROOT_DIR/Scripts/check_shell_scripts.sh" >/dev/null || {
  echo "error: check_shell_scripts.sh fails on the current tree" >&2
  exit 1
}

# Negative probe: an over-length Swift file must be rejected.
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

mkdir -p "$TMP_DIR/Scripts" "$TMP_DIR/Sources/VoicePi/Core" \
  "$TMP_DIR/Sources/VoicePi/AppIcon.appiconset" "$TMP_DIR/Sources/VoicePi/PromptLibrary"
cp "$ROOT_DIR/Scripts/check_source_structure.sh" "$TMP_DIR/Scripts/"
printf '// test fixture\n' > "$TMP_DIR/Package.swift"
touch "$TMP_DIR/Sources/VoicePi/Info.plist"
awk 'BEGIN { for (i = 1; i <= 801; i++) print "let v" i " = " i }' \
  > "$TMP_DIR/Sources/VoicePi/Core/TooLong.swift"

if (cd "$TMP_DIR" && sh ./Scripts/check_source_structure.sh >/dev/null 2>&1); then
  echo "error: check_source_structure.sh accepted an 801-line Swift file" >&2
  exit 1
fi

echo "Lint wiring test passed."
