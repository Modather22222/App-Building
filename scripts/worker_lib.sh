#!/usr/bin/env bash
# Pure helpers from scripts/worker.sh, kept sourceable by the CI smoke test.
# No side effects on source: all functions only act when called.

jitter() { # jitter <seconds> → ±20% — desynchronizes parallel retry ladders.
  awk -v s="$1" -v seed="$((RANDOM * $$ % 100000))" \
    'BEGIN { srand(seed); printf "%d", s * (0.8 + rand() * 0.4) }'
}

is_permanent_failure() { # is_permanent_failure <logfile> — 0 = never retryable.
  local log="$1"
  tail -c 4000 "$log" 2>/dev/null | grep -qiE \
    "couldn.?t find remote ref|repository not found|authentication failed|bad credentials|terminal prompts disabled|refusing to allow .*token to create or update workflow|permission to .* denied|resource not accessible"
}

prune_old_apps() { # prune_old_apps <monorepo-dir> <days>
  # Age is git's: the last commit touching apps/<id> is its last build.
  # Orphan-proof (dirs whose DB rows were cleaned still age out) and retry-
  # aware (a retry push refreshes the path date). Deletions ride the
  # worker's own commit, so no extra push/race.
  local mono="$1" days="$2" app_dir app_rel last_ts epoch
  [[ "$days" =~ ^[0-9]+$ ]] || return 0
  epoch=$(( $(date -u +%s) - days * 86400 ))
  for app_dir in "${mono}"/apps/*; do
    [[ -d "$app_dir" ]] || continue
    app_rel="${app_dir#"${mono}/"}"
    last_ts=$(git -C "$mono" log -1 --format=%ct -- "$app_rel" 2>/dev/null || echo "")
    if [[ "$last_ts" =~ ^[0-9]+$ && "$last_ts" -lt "$epoch" ]]; then
      rm -rf "$app_dir"
      echo "pruned shipped app sources: ${app_rel} (untouched for ${days}d)"
    fi
  done
}
