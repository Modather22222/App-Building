#!/usr/bin/env bash
# Fast, offline gates for the factory worker's pure helpers. Runs in CI on
# every scripts/ change and locally before shipping worker edits.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bash -n "$ROOT/scripts/worker.sh"
bash -n "$ROOT/scripts/worker_lib.sh"
# shellcheck source=scripts/worker_lib.sh
source "$ROOT/scripts/worker_lib.sh"

# Retry jitter stays inside ±20% of the requested backoff.
for seconds in 15 30 120; do
  for _ in 1 2 3; do
    got="$(jitter "$seconds")"
    low=$((seconds * 8 / 10))
    high=$((seconds * 12 / 10))
    if (( got < low || got > high )); then
      echo "FAIL: jitter($seconds) = $got outside [$low,$high]"
      exit 1
    fi
  done
done

# Only structural failures stop the retry ladder immediately.
log="$(mktemp)"
echo "fatal: couldn't find remote ref main" > "$log"
is_permanent_failure "$log" || { echo "FAIL: dead ref must be permanent"; exit 1; }
echo "secondary rate limit exceeded, retry later" > "$log"
if is_permanent_failure "$log"; then
  echo "FAIL: rate limit must remain retryable"
  exit 1
fi
rm -f "$log"

# Git-age prune: old app dir leaves the tree, freshly touched one survives.
repo="$(mktemp -d)"
(
  cd "$repo"
  git init -q .
  git config user.email smoke@local
  git config user.name smoke
  mkdir -p apps/old apps/fresh
  echo x > apps/old/pubspec.yaml
  echo x > apps/fresh/pubspec.yaml
  git add -A
  GIT_AUTHOR_DATE='2020-01-01T00:00:00Z' GIT_COMMITTER_DATE='2020-01-01T00:00:00Z' \
    git commit -qm seeded
  echo y > apps/fresh/main.dart
  git add -A
  git commit -qm fresh
)
prune_old_apps "$repo" 2
if [[ -d "$repo/apps/old" || ! -d "$repo/apps/fresh" ]]; then
  echo "FAIL: prune kept an old dir or removed a fresh one"
  exit 1
fi
rm -rf "$repo"

echo "worker smoke OK"
