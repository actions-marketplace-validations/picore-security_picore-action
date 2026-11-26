# picore-action

GitHub Action for application security. It scans your repository with [Trivy](https://trivy.dev) for:

| Scan type    | What it finds                                                  |
|--------------|----------------------------------------------------------------|
| `dependency` | Known vulnerabilities (CVE/GHSA) in your dependencies          |
| `secret`     | Hard-coded secrets (API keys, tokens, private keys…)           |
| `iac`        | Misconfigurations in Dockerfile, Terraform, Kubernetes, etc.   |

Then it uploads the results to the [picore](https://picore.dev) platform.

The action is made of two sub-actions that can also be used on their own:

- **`scan`** runs Trivy, writes `trivy.json` and `meta.json` (plus `trivy.sarif` if you ask for it) to `output-dir`, and adds a summary table to the job.
- **`upload`** sends the report to picore with the [picore CLI](https://www.npmjs.com/package/@picore/cli) (`@picore/cli`), authenticated with your service account. The CLI attaches the scan to the repository, branch and commit of the git checkout (on pull requests, the source branch). It needs Node.js 22, which the action sets up with `actions/setup-node`.

## Usage

### Full action (scan + upload)

```yaml
jobs:
  security:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: picore-hq/picore-action@v0.0.2
        with:
          client-id: ${{ secrets.PICORE_CLIENT_ID }}
          client-secret: ${{ secrets.PICORE_CLIENT_SECRET }}
          fail-on: critical           # break the build on critical findings
```

Without `client-id`, the upload is skipped and only the scan runs.

The upload needs the git checkout of the repository (with an `origin` remote): run it after `actions/checkout`.

### Scan only, with GitHub Code Scanning

```yaml
permissions:
  contents: read
  security-events: write
steps:
  - uses: actions/checkout@v4
  - id: picore
    uses: picore-hq/picore-action/scan@v0.0.2
    with:
      sarif: "true"
      fail-on: high
  - uses: github/codeql-action/upload-sarif@v3
    if: always()
    with:
      sarif_file: ${{ steps.picore.outputs.sarif-path }}
```

### Scan and upload in separate jobs

```yaml
jobs:
  scan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: picore-hq/picore-action/scan@v0.0.2
      - uses: actions/upload-artifact@v4
        with: { name: picore-results, path: picore-results }

  upload:
    needs: scan
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4   # the CLI reads repository, branch and commit from git
      - uses: actions/download-artifact@v4
        with: { name: picore-results, path: picore-results }
      - uses: picore-hq/picore-action/upload@v0.0.2
        with:
          client-id: ${{ secrets.PICORE_CLIENT_ID }}
          client-secret: ${{ secrets.PICORE_CLIENT_SECRET }}
```

## Inputs

### Scan (`picore-action` and `picore-action/scan`)

| Input | Default | Description |
|---|---|---|
| `scan-types` | `dependency,secret,iac` | Scan types to run |
| `path` | `.` | Path to scan |
| `severity` | `UNKNOWN,LOW,MEDIUM,HIGH,CRITICAL` | Severities to report |
| `ignore-unfixed` | `false` | Ignore vulnerabilities with no fix available |
| `skip-dirs` | | Comma-separated directories to skip |
| `sarif` | `false` | Also write a SARIF file |
| `fail-on` | `none` | Fail if findings at or above `low` / `medium` / `high` / `critical` exist |
| `output-dir` | `picore-results` | Where results are written |
| `trivy-version` | `latest` | Trivy version to install (for example `v0.76.2`) |

### Upload (`picore-action` and `picore-action/upload`)

| Input | Default | Description |
|---|---|---|
| `client-id` | | picore service account client ID (needs the `scan:upload` permission) |
| `client-secret` | | picore service account client secret |
| `api-url` | `https://picore.dev/api/v1` | picore API base URL |
| `cli-version` | `0.0.5` | Version of `@picore/cli` used for the upload |
| `fail-on-upload-error` | `true` | Fail the job if the upload fails (otherwise only a warning) |
| `output-dir` | `picore-results` | Directory that holds the scan results |

## Outputs

| Output | Description |
|---|---|
| `critical`, `high`, `medium`, `low`, `total` | Number of findings |
| `report-path` | Path to the Trivy JSON report |
| `sarif-path` | Path to the SARIF report |
| `scan-id` | ID of the scan created in picore (upload only) |

## Release

Push a semver tag to create a GitHub Release automatically and move the major tag (`v0` for `v0.x.y`) to it:

```bash
git tag v0.0.2
git push origin v0.0.2
```

## License

MIT
