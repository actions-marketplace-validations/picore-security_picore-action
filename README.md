# picore-action

GitHub Action for application security. It scans your repository for:

| Scan type    | What it finds                                                  | Tool |
|--------------|----------------------------------------------------------------|------|
| `code-security` | Vulnerabilities in your code: injections (SQL, command, code), path traversal, SSRF, XSS, insecure deserialization, disabled TLS checks, weak crypto… for JS/TS, Python, Java, Go, PHP, Ruby and C#, including flows across files | Opengrep with the picore rules |
| `sbom` | Inventory of the packages: a CycloneDX SBOM (packages, licenses, dependency graph), shown in picore under Inventory → BOM. No finding | Trivy |
| `code-quality` | Lines of code per language, complexity, duplication, dead Python code. Shown in the job summary, and uploaded when the organization collects code quality (limits set in picore, Rules & Policies); never counted as a vulnerability; no dependency needs to be installed | scc, Lizard, jscpd, Vulture |
| `dependency` | Known vulnerabilities (CVE/GHSA) in your dependencies          | Trivy |
| `secret`     | Hard-coded secrets (API keys, tokens, private keys…)           | Trivy |
| `iac`        | Misconfigurations in Dockerfile, Terraform, Kubernetes, etc.   | Trivy |

Then it uploads the findings to the [picore](https://www.picore.dev) platform, which applies your organization's **build policy** (Rules & Policies → Policies) and tells the action whether the build must fail.

The action runs the [picore CLI](https://www.npmjs.com/package/@picore/cli) in the picore scanner image (`ghcr.io/picore-security/picore-cli`), which ships the CLI and pinned versions of the scanners. It is a Docker action: **it runs on Linux runners** (`ubuntu-latest`, `ubuntu-24.04-arm`, or self-hosted Linux runners with Docker). The scans only read files, so a Linux job gives the same results for any project, including macOS or Windows ones.

Only findings are uploaded, never your source code.

## Usage

### Full action (scan + upload + build policy)

```yaml
jobs:
  security:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: picore-security/picore-action@v0.1.0
        with:
          client-id: ${{ secrets.PICORE_CLIENT_ID }}
          client-secret: ${{ secrets.PICORE_CLIENT_SECRET }}
```

The job fails when picore's build policy says so: configure it once for the whole organization in **Rules & Policies → Policies**. A rule is a minimum severity plus "new findings only", for every scan type or per scan type. A finding is new when the latest scan of the default branch did not detect it (on a pull request: introduced by its commits), so also run the action on the default branch to give pull requests a baseline. Findings marked as false positive, accepted risk or won't fix never block.

Without `client-id`, the upload is skipped: the action only scans and reports, and never fails on findings.

With `client-id`, the organization rules managed in picore (Rules & Policies → Rules: custom code and secret rules, picore rules turned off) are applied to the scan.

The upload needs the git checkout of the repository (with an `origin` remote): run it after `actions/checkout`.

### Scan only, with GitHub Code Scanning

```yaml
permissions:
  contents: read
  security-events: write
steps:
  - uses: actions/checkout@v4
  - id: picore
    uses: picore-security/picore-action/scan@v0.1.0
    with:
      sarif: "true"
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
      - uses: picore-security/picore-action/scan@v0.1.0
      - uses: actions/upload-artifact@v4
        with: { name: picore-results, path: picore-results }

  upload:
    needs: scan
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4   # the CLI reads repository, branch and commit from git
      - uses: actions/download-artifact@v4
        with: { name: picore-results, path: picore-results }
      - uses: picore-security/picore-action/upload@v0.1.0
        with:
          client-id: ${{ secrets.PICORE_CLIENT_ID }}
          client-secret: ${{ secrets.PICORE_CLIENT_SECRET }}
```

## Inputs

### Scan (`picore-action` and `picore-action/scan`)

| Input | Default | Description |
|---|---|---|
| `scan-types` | `all` | `all` runs every scan type of the picore image (new types are picked up automatically), or a comma-separated list: `code-security`, `dependency`, `secret`, `iac`, `code-quality`, `sbom` |
| `path` | `.` | Directory to scan, relative to the workspace (e.g. `services/api` in a monorepo). Finding paths stay relative to the repository root |
| `skip-dirs` | | Comma-separated directories to skip (`node_modules` is always skipped) |
| `sarif` | `false` | Also write SARIF files (one per tool, in `<output-dir>/sarif`) |
| `output-dir` | `picore-results` | Where results are written |

### Upload (`picore-action` and `picore-action/upload`)

| Input | Default | Description |
|---|---|---|
| `client-id` | | picore service account client ID (needs the `scan:upload` permission) |
| `client-secret` | | picore service account client secret |
| `api-url` | `https://www.picore.dev/api/v1` | picore API base URL |
| `fail-on-upload-error` | `true` | `picore-action/upload` only: fail the job if the upload fails or the build policy cannot be evaluated (otherwise only a warning). `picore-action` always fails the job in that case |
| `output-dir` | `picore-results` | Directory that holds the scan results |

## Outputs

| Output | Description |
|---|---|
| `critical`, `high`, `medium`, `low`, `total` | Number of findings |
| `report-path` | Path to the picore scan report (`report.json`) |
| `sarif-path` | Directory holding the SARIF files (pass it to `upload-sarif`) |
| `sbom-path` | Path to the CycloneDX SBOM (`sbom.cdx.json`, scan type `sbom`) |
| `sbom-id` | ID of the SBOM recorded in picore (upload only) |
| `scan-id` | ID of the scan created in picore (upload only) |
| `verdict` | Build policy verdict: `pass`, `fail` or `error` (upload only) |

## Results

`output-dir` contains:

- `report.json` — findings normalized by picore (what is uploaded), with counts per scan type and severity;
- `trivy.json` and `opengrep.json` — the tools' raw reports;
- `sarif/trivy.sarif` and `sarif/opengrep.sarif` — when `sarif` is `true`;
- `sbom.cdx.json` — the CycloneDX SBOM (packages, licenses, dependency graph), with the `sbom` scan type. Uploaded to picore (Inventory → BOM) for the default branch, and for the branches matching the organization's SBOM branches (Settings → Configuration).

## Upgrading from v0.0.x

- The build is no longer failed by the action itself: `fail-on` is replaced by the build policy in picore (Rules & Policies → Policies).
- `severity`, `trivy-version`, `cli-version` and `ignore-unfixed` are removed: the scanner versions are pinned by the picore image.
- `fail-on-upload-error` is only on `picore-action/upload`: `picore-action` always fails the job when the upload fails or the build policy cannot be evaluated (use `continue-on-error: true` on the step to keep it informative).
- The action moved to `picore-security/picore-action` (the old `picore-hq/picore-action` path redirects).
- `report-path` now points to `report.json`; Trivy's raw report is still written to `trivy.json`.
- The action is now a Docker action and runs on Linux runners only.

## Release

1. Release `@picore/cli`: it publishes the scanner image `ghcr.io/picore-security/picore-cli:<version>`.
2. Set that image (pinned by digest) in `action.yml`, `scan/action.yml` and `upload/action.yml`.
3. Push a semver tag to create a GitHub Release and move the major tag (`v0` for `v0.x.y`):

```bash
git tag v0.1.0
git push origin v0.1.0
```

## License

MIT
