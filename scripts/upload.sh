#!/usr/bin/env bash
# Uploads the Trivy report produced by scan.sh to picore with the picore CLI (@picore/cli).
# The CLI detects the repository, branch and commit from the git checkout.
set -euo pipefail

: "${PICORE_API_URL:=https://picore.dev/api/v1}"
: "${PICORE_OUTPUT_DIR:=picore-results}"
: "${PICORE_CLI_VERSION:=0.0.5}"
: "${PICORE_FAIL_ON_UPLOAD_ERROR:=true}"

log() { echo "[picore/upload] $*"; }
fail() {
  if [ "$PICORE_FAIL_ON_UPLOAD_ERROR" = "true" ]; then echo "::error::$*"; exit 1; fi
  echo "::warning::$*"; exit 0
}

if [ -z "${PICORE_CLIENT_ID:-}" ] || [ -z "${PICORE_CLIENT_SECRET:-}" ]; then
  fail "client-id and client-secret are required to upload results"
fi

report="$PICORE_OUTPUT_DIR/trivy.json"
meta="$PICORE_OUTPUT_DIR/meta.json"
[ -s "$report" ] || fail "Report not found: $report (run picore/scan first)"
[ -s "$meta" ]   || fail "Scan metadata not found: $meta (run picore/scan first)"

picore=(npx --yes "@picore/cli@$PICORE_CLI_VERSION")

type_flags=()
while read -r t; do type_flags+=(--scan-types "$t"); done < <(jq -r '.scan_types[]' "$meta")

log "Using @picore/cli@$PICORE_CLI_VERSION against $PICORE_API_URL"
"${picore[@]}" config set API_BASE_URL "$PICORE_API_URL" >/dev/null \
  || fail "Could not configure the picore CLI"
"${picore[@]}" auth --client-id "$PICORE_CLIENT_ID" --client-secret "$PICORE_CLIENT_SECRET" >/dev/null \
  || fail "picore authentication failed"

log "Uploading scan results"
out="$("${picore[@]}" upload scan \
  --tool-name trivy "${type_flags[@]}" \
  --trigger-type pipeline \
  --started-at "$(jq -r '.started_at' "$meta")" \
  --results-file "$report" \
  --json)" || fail "picore upload failed"

scan_id="$(jq -r '.scan.id' <<<"$out")"
log "Uploaded — scan id $scan_id (branch $(jq -r '.branch' <<<"$out"), commit $(jq -r '.commit.id' <<<"$out"))"
if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "scan-id=$scan_id" >> "$GITHUB_OUTPUT"; fi
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  jq -r '"\n✅ Results uploaded to picore (scan `\(.scan.id)`, branch `\(.branch)`)"
    + (if .scan.findings then
         " — \(.scan.findings.created) new, \(.scan.findings.updated) known, \(.scan.findings.reopened) reopened, \(.scan.findings.resolved) resolved"
       else "" end)' <<<"$out" >> "$GITHUB_STEP_SUMMARY"
fi
exit 0
