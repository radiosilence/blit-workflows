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

## `sdo-upgrade`

Reusable workflow that runs [`sdo upgrade`](https://github.com/radiosilence/sando#upgrading) in the calling repository, which moves askamastar, askama_datastar, koan-kit-web, sando and `sdo` to their latest releases, and merges the result once its checks have passed.

```yaml
name: sdo upgrade

on:
  schedule:
    - cron: "17 5 * * *"
  workflow_dispatch:

permissions: {}

jobs:
  upgrade:
    permissions:
      actions: read
      checks: read
      contents: read
      issues: write
      statuses: read
    uses: radiosilence/blit-workflows/.github/workflows/sdo-upgrade.yml@<sha>
    with:
      check: Checks
      command: mise run web:css
      app-client-id: ${{ vars.SDO_UPGRADE_CLIENT_ID }}
    secrets:
      app-private-key: ${{ secrets.SDO_UPGRADE_PRIVATE_KEY }}
```

It installs the tools in the repository's `mise.toml` and the latest `sdo`, and then:

| What happens | What it does |
|---|---|
| Nothing is behind | Nothing |
| The upgrade and `command` succeed | Opens a pull request from the branch `sdo-upgrade`, or updates the one that is open |
| The upgrade is refused or does not compile, or `command` fails | Opens an issue labelled `sdo-upgrade` with the error, or updates the one that is open. A later run that succeeds closes it |
| It cannot tell what is behind | Fails |

`command` is for what the repository generates from the crates and commits, such as a stylesheet, and may be left out.

It waits up to an hour for the pull request's checks and merges only when `check` has passed, nothing else on the commit has failed and every workflow run of it has ended, whether or not the repository requires any check. If one fails, the pull request stays open; if `check` is missing or never ends, the run fails as well. The next run takes it up from there. So name the check that speaks for all the others.

A person can take over the pull request: once the branch has a commit by anyone else, the job neither changes nor merges it. One that is closed without merging is not opened again until something else is released.

The checks do not see how a page looks, which a release of koan-kit-web can change. In a repository that deploys from `main`, a merge deploys.

### The GitHub App

A pull request opened with `GITHUB_TOKEN` starts no checks, and a merge made with it starts nothing on `main`, so both are made by a GitHub App. It needs:

- the repository permissions Contents and Pull requests, both read and write, and no webhook;
- to be installed on each repository that calls this;
- in each of them, the variable `SDO_UPGRADE_CLIENT_ID` and the secret `SDO_UPGRADE_PRIVATE_KEY`.

Whoever can push a branch to a calling repository can read that secret, and with it push to every repository the app is installed on. So it should be an app of its own rather than one that is installed on a repository with more to lose, such as jaritanet. It has no permission to change workflows, and an upgrade that would change anything in `.github` is refused.

The key is held only by the job that pushes and merges, which runs nothing from the repository. The new releases are compiled, and `command` is run, in another job, whose token can only read.
