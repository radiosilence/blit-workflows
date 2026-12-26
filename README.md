# blit-workflows
Re-useable workflows for deploying parts of my infra.

## `macos-notarise`

Composite action that signs Mach-O binaries in place with a Developer ID and notarises them. Unsigned binaries downloaded through a browser are quarantined and Gatekeeper refuses to run them; after this they run without `xattr`. Run it between `cargo build` and packaging so the archive carries the signed bytes. A bare binary cannot hold a stapled ticket, so Gatekeeper checks the ticket online the first time it runs.

```yaml
- if: runner.os == 'macOS'
  uses: radiosilence/blit-workflows/macos-notarise@<sha>
  with:
    binaries: |
      target/${{ matrix.target }}/release/mybin
    certificate-p12: ${{ secrets.MACOS_CERTIFICATE_P12 }}
    certificate-password: ${{ secrets.MACOS_CERTIFICATE_PASSWORD }}
    api-key-p8: ${{ secrets.APPLE_API_KEY_P8 }}
    api-key-id: ${{ secrets.APPLE_API_KEY_ID }}
    api-issuer-id: ${{ secrets.APPLE_API_ISSUER_ID }}
```

It fails when a secret is empty rather than shipping an unsigned binary, so gate the step to events that have the secrets (pushes to the default branch, not pull requests from forks).

## `supersede`

Composite action that cancels the default branch's older runs of the calling workflow when a newer push has made them redundant. The account has few macOS runners, and without this a burst of merges queues every intermediate commit's builds ahead of the latest one's.

It keeps a run whose commit changes the version, or is titled `release: `, since that run may release; one whose macOS jobs have started, since cancelling it wastes the slowest work; and any run it cannot look up. Give it a job of its own, so that only that job holds a token that can cancel runs:

```yaml
supersede:
  name: Supersede older runs
  runs-on: ubuntu-latest
  timeout-minutes: 5
  if: github.ref == 'refs/heads/main' && github.event_name == 'push'
  permissions:
    actions: write
    contents: read
  steps:
    - uses: radiosilence/blit-workflows/supersede@<sha>
```

The version is the first line of `Cargo.toml` that starts with `version = `; `version-file` and `version-pattern` say otherwise. `dry-run: true` only reports.

The calling workflow must run what a cancelled run would have: either everything on each push, or whatever changed since the last commit whose run passed.

## `main-red`

Reusable workflow that opens an issue labelled `main-red` when a workflow fails on `main`, and closes it when one passes. There is one issue for each time `main` breaks, however many runs fail before it is fixed, so automation can start from the issue being opened. A run is ignored once `main` has a newer commit.

```yaml
name: Main red

on:
  workflow_run:
    workflows: [CI/CD]
    branches: [main]
    types: [completed]

permissions: {}

jobs:
  report:
    permissions:
      actions: read
      contents: read
      issues: write
    uses: radiosilence/blit-workflows/.github/workflows/main-red.yml@<sha>
```

Name one workflow: a pass of any closes the issue.
