#!/usr/bin/env bash
# Runs Trivy on the workspace and writes results to $PICORE_OUTPUT_DIR:
#   trivy.json   raw Trivy report (what gets uploaded to picore)
#   meta.json    scan metadata (scan types, timestamps, status, counts)
#   trivy.sarif  optional, for GitHub Code Scanning
set -euo pipefail

: "${PICORE_SCAN_TYPES:=dependency,secret,iac}"
: "${PICORE_SCAN_PATH:=.}"
: "${PICORE_SEVERITY:=UNKNOWN,LOW,MEDIUM,HIGH,CRITICAL}"
: "${PICORE_IGNORE_UNFIXED:=false}"
: "${PICORE_SKIP_DIRS:=}"
: "${PICORE_SARIF:=false}"
: "${PICORE_OUTPUT_DIR:=picore-results}"
: "${PICORE_TRIVY_VERSION:=latest}"

log() { echo "[picore/scan] $*"; }

# ── Map picore scan types to Trivy scanners ──────────────────────────────────
scanners=()
scan_types=()
IFS=',' read -ra requested <<< "$PICORE_SCAN_TYPES"
for t in "${requested[@]}"; do
  t="$(echo "$t" | tr -d '[:space:]')"
  case "$t" in
    dependency) scanners+=(vuln);      scan_types+=(dependency) ;;
    secret)     scanners+=(secret);    scan_types+=(secret) ;;
    iac)        scanners+=(misconfig); scan_types+=(iac) ;;
    "") ;;
    *) echo "::error::Unsupported scan type '$t' (allowed: dependency, secret, iac)"; exit 1 ;;
  esac
done
if [ ${#scanners[@]} -eq 0 ]; then
  echo "::error::No scan type selected"; exit 1
fi

# ── Install Trivy if missing ─────────────────────────────────────────────────
if ! command -v trivy >/dev/null 2>&1; then
  bin_dir="${RUNNER_TEMP:-/tmp}/picore-bin"
  mkdir -p "$bin_dir"
  log "Installing Trivy ($PICORE_TRIVY_VERSION)"
  version_arg=()
  [ "$PICORE_TRIVY_VERSION" != "latest" ] && version_arg=("$PICORE_TRIVY_VERSION")
  curl -sSfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh \
    | sh -s -- -b "$bin_dir" ${version_arg[@]+"${version_arg[@]}"}
  export PATH="$bin_dir:$PATH"
  [ -n "${GITHUB_PATH:-}" ] && echo "$bin_dir" >> "$GITHUB_PATH"
fi
log "$(trivy --version | head -1)"

# ── Run the scan ─────────────────────────────────────────────────────────────
mkdir -p "$PICORE_OUTPUT_DIR"
report="$PICORE_OUTPUT_DIR/trivy.json"

args=(fs "$PICORE_SCAN_PATH"
  --scanners "$(IFS=,; echo "${scanners[*]}")"
  --severity "$PICORE_SEVERITY"
  --format json --output "$report"
  --exit-code 0 --quiet)
[ "$PICORE_IGNORE_UNFIXED" = "true" ] && args+=(--ignore-unfixed)
if [ -n "$PICORE_SKIP_DIRS" ]; then
  IFS=',' read -ra dirs <<< "$PICORE_SKIP_DIRS"
  for d in "${dirs[@]}"; do args+=(--skip-dirs "$(echo "$d" | xargs)"); done
fi
# Never scan our own output directory
args+=(--skip-dirs "$PICORE_OUTPUT_DIR")

started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
log "trivy ${args[*]}"
status=completed
trivy "${args[@]}" || status=failed
completed_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

if [ "$status" = failed ] || [ ! -s "$report" ]; then
  echo "::error::Trivy scan failed"
  jq -n --arg s "$started_at" --arg c "$completed_at" --argjson t "$(printf '%s\n' "${scan_types[@]}" | jq -R . | jq -s .)" \
    '{tool_name:"trivy", scan_types:$t, status:"failed", started_at:$s, completed_at:$c}' > "$PICORE_OUTPUT_DIR/meta.json"
  exit 1
fi

# ── Count findings by severity ───────────────────────────────────────────────
counts="$(jq '
  [ .Results[]? | (.Vulnerabilities[]?, .Misconfigurations[]?, .Secrets[]?) | .Severity ]
  | { critical: map(select(.=="CRITICAL")) | length,
      high:     map(select(.=="HIGH"))     | length,
      medium:   map(select(.=="MEDIUM"))   | length,
      low:      map(select(.=="LOW"))      | length,
      unknown:  map(select(.=="UNKNOWN"))  | length,
      total:    length }' "$report")"

jq -n \
  --arg s "$started_at" --arg c "$completed_at" \
  --argjson t "$(printf '%s\n' "${scan_types[@]}" | jq -R . | jq -s .)" \
  --argjson counts "$counts" \
  '{tool_name:"trivy", scan_types:$t, status:"completed", started_at:$s, completed_at:$c, counts:$counts}' \
  > "$PICORE_OUTPUT_DIR/meta.json"

# ── Optional SARIF for GitHub Code Scanning ──────────────────────────────────
sarif_path=""
if [ "$PICORE_SARIF" = "true" ]; then
  sarif_path="$PICORE_OUTPUT_DIR/trivy.sarif"
  trivy convert --format sarif --output "$sarif_path" "$report"
fi

# ── Outputs & job summary ────────────────────────────────────────────────────
get() { echo "$counts" | jq -r ".$1"; }
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "report-path=$report"
    echo "meta-path=$PICORE_OUTPUT_DIR/meta.json"
    echo "sarif-path=$sarif_path"
    for k in critical high medium low total; do echo "$k=$(get $k)"; done
  } >> "$GITHUB_OUTPUT"
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### 🛡️ picore scan"
    echo
    echo "Scan types: \`$(IFS=,; echo "${scan_types[*]}")\` — path: \`$PICORE_SCAN_PATH\`"
    echo
    echo "| Critical | High | Medium | Low | Unknown | Total |"
    echo "|---:|---:|---:|---:|---:|---:|"
    echo "| $(get critical) | $(get high) | $(get medium) | $(get low) | $(get unknown) | **$(get total)** |"
    if [ "$(get total)" -gt 0 ]; then
      echo
      echo "<details><summary>Top findings</summary>"
      echo
      echo "| Severity | Type | ID | Target | Title |"
      echo "|---|---|---|---|---|"
      jq -r '
        def rank: {"CRITICAL":0,"HIGH":1,"MEDIUM":2,"LOW":3,"UNKNOWN":4}[.] // 5;
        [ .Results[]? as $r
          | ( ($r.Vulnerabilities[]?   | {s:.Severity, k:"dependency", id:.VulnerabilityID, t:($r.Target+" ("+.PkgName+" "+.InstalledVersion+")"), title:(.Title // "")}),
              ($r.Misconfigurations[]? | {s:.Severity, k:"iac",        id:.ID,              t:$r.Target, title:(.Title // "")}),
              ($r.Secrets[]?           | {s:.Severity, k:"secret",     id:.RuleID,          t:($r.Target+":"+(.StartLine|tostring)), title:(.Title // "")}) ) ]
        | sort_by(.s|rank) | .[:50][]
        | "| \(.s) | \(.k) | \(.id) | `\(.t)` | \(.title | gsub("\\|";"\\\\|") | .[:120]) |"' "$report"
      echo
      echo "</details>"
    fi
  } >> "$GITHUB_STEP_SUMMARY"
fi

log "Done: $(get total) findings (critical=$(get critical), high=$(get high), medium=$(get medium), low=$(get low))"
