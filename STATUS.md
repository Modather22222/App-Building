# Status page

The app has no hosted status page yet; this file is the owner-facing source
of truth. All checks are automated GitHub Actions on the public repository.

| Check | Cadence | What it proves | Failure path |
|---|---|---|---|
| Uptime (`.github/workflows/uptime.yml`) | every 30 min | auth health 200, REST 200, both edge gateways 401 (JWT required) | deduped `factory_alerts` row + external Sentry envelope; run stays red |
| Nightly backup | 03:00 UTC | pg_dump → sha256 → private B2 bucket | `factory_alerts(kind=backup_failed)` |
| Worker sweep + alert dispatch | every 10 min | stale rows quarantined, alerts delivered | alert consumer |
| Worker shell check | on `scripts/**` changes | bash -n, jitter bounds, failure classification, git-age prune | red check on the PR/push |
| Android arm64 APK | every push to `main` | analyze, 51 tests, signed APK + AAB, rolling release | red check |

## Reading live status

- GitHub Actions tab: `https://github.com/Modather22222/App-Building/actions`
- Last healthy uptime probe: `GET /rest/v1/factory_settings?key=eq.uptime_last_ok`
  via the service key (`true` = all four probes green).
- Backups: private `app-building` bucket on Backblaze B2, `backups/backup-*.dump.gz`.
- Errors: Sentry project (DSN is set both as a repo secret and an Edge Function secret).

Owner SPOFs still worth addressing: Play Console submission and DNS/domain
hosting for a real public status page. The dashboard secrets are mirrored in
the Supabase project; GitHub secrets mirror them for Actions.
