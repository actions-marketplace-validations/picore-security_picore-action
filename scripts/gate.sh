#!/usr/bin/env bash
# Fails the job if findings at or above $PICORE_FAIL_ON severity exist.
set -euo pipefail

: "${PICORE_FAIL_ON:=none}"
: "${PICORE_OUTPUT_DIR:=picore-results}"

threshold="$(echo "$PICORE_FAIL_ON" | tr '[:upper:]' '[:lower:]')"
case "$threshold" in
  none|"") exit 0 ;;
  critical) levels=(critical) ;;
  high)     levels=(critical high) ;;
  medium)   levels=(critical high medium) ;;
  low)      levels=(critical high medium low) ;;
  *) echo "::error::Invalid fail-on value '$PICORE_FAIL_ON' (none, low, medium, high, critical)"; exit 1 ;;
esac

meta="$PICORE_OUTPUT_DIR/meta.json"
[ -s "$meta" ] || { echo "::error::Scan metadata not found: $meta"; exit 1; }

n=0
for l in "${levels[@]}"; do n=$(( n + $(jq -r ".counts.$l // 0" "$meta") )); done

if [ "$n" -gt 0 ]; then
  echo "::error::picore: $n finding(s) at severity '$threshold' or above"
  exit 1
fi
echo "[picore/gate] No finding at severity '$threshold' or above"
