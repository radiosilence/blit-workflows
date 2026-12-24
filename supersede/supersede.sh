#!/usr/bin/env bash
# Cancels older push runs of this workflow on this branch. Best effort: whatever
# cannot be looked up is left to finish, since cancelling a release halfway
# costs more than a wasted run.
set -uo pipefail

repo=$GITHUB_REPOSITORY
workflow=${GITHUB_WORKFLOW_REF%@*}
workflow=${workflow##*/}

version_at() {
  local content
  content=$(gh api -H "Accept: application/vnd.github.raw+json" "repos/$repo/contents/$VERSION_FILE?ref=$1") &&
    grep -m1 -E "$VERSION_PATTERN" <<<"$content"
}

# Whether the commit leaves the version as its parent had it, and so releases
# nothing. False when either version cannot be read.
keeps_version() {
  local parent before after
  parent=$(gh api "repos/$repo/commits/$1" --jq '.parents[0].sha // empty') && [ -n "$parent" ] || return 1
  before=$(version_at "$parent") && after=$(version_at "$1") || return 1
  [ -n "$before" ] && [ "$before" = "$after" ]
}

for status in requested queued pending waiting in_progress; do
  gh run list --repo "$repo" --workflow "$workflow" --branch "$GITHUB_REF_NAME" --event push --status "$status" --limit 100 \
    --json databaseId,headSha,displayTitle --jq '.[] | "\(.databaseId) \(.headSha) \(.displayTitle)"' || true
done | sort -u | while read -r id sha title; do
  [ "$id" -lt "$GITHUB_RUN_ID" ] || continue
  case "$title" in "release: "*)
    echo "keeping $id: a release ($title)"
    continue
    ;;
  esac
  if ! keeps_version "$sha"; then
    echo "keeping $id: it may release ($title)"
    continue
  fi
  if ! started=$(gh api --paginate "repos/$repo/actions/runs/$id/jobs?per_page=100" \
    --jq '.jobs[] | select((.labels | join(" ") | test("xcode|macos")) and (.status == "in_progress" or (.status == "completed" and .conclusion != "skipped" and .conclusion != "cancelled"))) | .name'); then
    echo "keeping $id: its jobs cannot be listed ($title)"
    continue
  fi
  if [ -n "$started" ]; then
    echo "keeping $id: its macOS work has started ($title)"
    continue
  fi
  echo "cancelling $id: superseded ($title)"
  [ "$DRY_RUN" = true ] || gh run cancel "$id" --repo "$repo" || true
done
