#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)

failures=0

check_script() {
  script_path="$1"
  relative_path=${script_path#"$ROOT_DIR"/}

  first_line=$(sed -n '1p' "$script_path")
  case "$first_line" in
    '#!/bin/sh'|'#!/usr/bin/env bash'|'#!/bin/bash')
      ;;
    *)
      echo "error: $relative_path must start with '#!/bin/sh' (or '#!/usr/bin/env bash' when bash features are required); found: $first_line" >&2
      failures=$((failures + 1))
      ;;
  esac

  if ! sed -n '1,4p' "$script_path" | grep -qE '^set -eu'; then
    echo "error: $relative_path must declare 'set -eu' (or stricter) within its first lines" >&2
    failures=$((failures + 1))
  fi

  case "$first_line" in
    '#!/bin/sh')
      if grep -n '\[\[' "$script_path" >/dev/null 2>&1; then
        echo "error: $relative_path uses bash-only syntax but declares #!/bin/sh; use POSIX sh or a bash shebang" >&2
        failures=$((failures + 1))
      fi
      ;;
  esac
}

for script_path in "$ROOT_DIR"/Scripts/*.sh; do
  check_script "$script_path"
done

for test_script_path in "$ROOT_DIR"/Tests/*.sh; do
  base_name=$(basename "$test_script_path")
  case "$base_name" in
    *_test.sh) ;;
    *)
      echo "error: shell regression tests in Tests/ must use the '_test.sh' suffix: $base_name" >&2
      failures=$((failures + 1))
      ;;
  esac
  check_script "$test_script_path"
done

for wrapper in "$ROOT_DIR"/Scripts/swiftw "$ROOT_DIR"/Scripts/swiftcw; do
  [ -f "$wrapper" ] || continue
  check_script "$wrapper"
done

if [ "$failures" -gt 0 ]; then
  echo "error: $failures shell script lint failure(s)" >&2
  exit 1
fi

echo "Shell script lint passed."
