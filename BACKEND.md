# BACKEND.md — Phase 2 (Supabase)

Status: **phase 2 shipped; phase 3 stress-proven (12/12) + multi-account pool live**.
Project ref: `loeaiuktjmhxeoxpyqjl` (remote MCP in `opencode.json`).

## Goals

Replace the mock layer with real persistence while keeping the app's shape intact:

- Mock auth → Supabase auth, **email + password only** (decision: no guest/anonymous mode; the
  onboarding flow ends at a sign-up/sign-in form instead of guest sign-in)
- Mock chat (`MockChatService`) → real chat/message rows (agent replies stay mock-generated until Phase 3)
- Simulated pipeline (`projects_providers.dart`) → projects/builds rows with real status timeline ✓ (row-status polling; the worker authors the truth)
- Plan meters → server-derived token accounting (authoritative, not client-filtered) **(later slice)**

## Schema (v1)

All tables in `public`, RLS **ON** on every table, keyed by `auth.uid()`.

### profiles
| column | type | notes |
|---|---|---|
| id | uuid PK | = `auth.users.id`, `on delete cascade` |
| display_name | text | UI nickname |
| plan | text default 'free' | `free` / `starter` / `pro` / `scale` — app metadata, NOT user_metadata (user-editable) |
| tokens_month | int default 0 | consumed this billing period |
| tokens_limit | int default 50 | per plan (free) |
| created_at | timestamptz default now() |

Trigger: on new `auth.users` row → insert profile (security definer function in private schema).

### chats
| column | type | notes |
|---|---|---|
| id | **text PK** | client-generated (`chat-…` id) — lets `create()` stay synchronous and keeps ids stable across local/degraded fallback |
| user_id | uuid FK profiles(id) |
| title | text | first prompt truncated |
| created_at / updated_at | timestamptz default now() |

### messages
| column | type | notes |
|---|---|---|
| id | **text PK** | client-generated (`u-…` / `a-…`) |
| chat_id | text FK chats(id) on delete cascade |
| role | text | `user` / `assistant` / `system` |
| content | text |
| created_at | timestamptz default now() |

Server side (applied via MCP): projects + **builds** (per pipeline run: stage timeline, gh run id, asset
size) land in the NEXT slice alongside the real pipeline (Phase 3/4), so the v1 migration stays minimal.

### Auth notes
- Email + password only (user decision). Supabase may require email confirmation per project setting —
  the sign-up flow detects `session == null` and instructs the user to confirm then sign in.
- Publishable key (`sb_publishable_…`) shipped via `--dart-define=SUPABASE_ANON_KEY` (CI reads the GitHub
  secret SUPABASE_ANON_KEY; local dev passes it on the command line). Without it the app runs backend-less.
- verified E2E via REST (2026-10-24): signup→profile trigger, password sign-in, chat+message inserts,
  RLS blocks foreign-user writes (403), anonymous reads return 0 rows, fake tokens → 401.

## Policies

- Every table: `authenticated` users get SELECT/INSERT/UPDATE (and DELETE for chats+projects) strictly
  where `user_id = auth.uid()`.
- `anon` role: zero policies → anonymous REST reads return 200 with **0 rows** (e2e-verified).

# Phase 3 slice 1 — the real build pipeline

## Flow

```
"Build this app" (chat)
  → projectsProvider.create()  : projects row (status generating, stage_times seeded)
  → edge function request-build: JWT-verified, row-ownership check, dispatches factory-worker.yml
  → GitHub Actions worker      : opencode codegen → public repo af-<slug>-<id> → dispatch build.yml → poll
  → request-build fn           : fires build-requested repository_dispatch → row 'dispatched'
  → worker job starts          : row 'dispatched' → 'generating' (first stage patch)
  → worker flips row status    : generating → pushing → queued → building → ready + apk_url + build_info (run id/number, APK size)
  → app polls (12 s)           : timeline + Apps tab update; Download APK / Repo buttons go live
```

## projects table (migration `phase3_projects`)

| column | type | notes |
|---|---|---|
| id | **text PK** | client-generated (`proj-…`, app owns insert) |
| user_id | uuid FK profiles(id) | owner; RLS all-own |
| name / prompt / summary | text | plan chunk + verbatim chat request |
| status | text | dispatched/generating/pushing/queued/building/ready/failed (check) |
| repo / apk_url / error | text | **worker-owned** (service role writes; app freezes them) |
| stage_times | jsonb | `{stage: iso, stage_done: iso……}` — app folds into timeline markers |
| created_at / updated_at | timestamptz | |

RLS: `projects_all_own` (authenticated). Anonymous reads → 200 with 0 rows (e2e-verified).

## Worker (`scripts/worker.sh` + `.github/workflows/factory-worker.yml`)

- One bash shell per build: ERR-trap writes `status=failed + error` back to Supabase on any fatal step.
- Model: `opencode/glm-5.3-flash-free` by default (workflow_dispatch `model` input / `FACTORY_MODEL`
  function secret override).
- Generated repos contain ONLY agent-written sources (pubspec, lib/, test, README); the copied
  `templates/app/build.yml` runs `flutter create --platforms android --org com.appbuilding` to
  scaffold gradle/manifest, then applies the known-good fixes (INTERNET permission, minify off for
  the R8/shared_preferences incident) — the agent never writes gradle.
- **Smoke-test gate + self-repair (in the worker, free public minutes)**: generated code must pass
  `flutter test` BEFORE pushing to the app repo; on failure the worker feeds the test output back
  to the agent for up to 2 repair passes. Default model `opencode/deepseek-v4.1-flash-free`
  (glm-5.3-flash-free shipped syntax slips); the model is a dispatch input / `FACTORY_MODEL` secret.
- **ALL repos public** (2026-10-26 decision): private-repo Actions hit GitHub's billing gate on the
  free plan ("job was not started — payments failed or spending limit") even with minutes available;
  public repos are unlimited and free. The factory repo was also briefly flipped private and every
  workflow startup-failed until reverted — public is the operating baseline now.

## request-build edge function ( deployed, verify_jwt: on )

JWT → auth.getUser → project ownership → (ready short-circuits) → GH dispatch.
Needs a function secret **FACTORY_GH_PAT** until then callers get 503 "factory is not configured yet".

## Factory repo secrets (GitHub)

- `FACTORY_GH_PAT` — set 2026-10-25 (classic repo+workflow scopes)
- `SUPABASE_SERVICE_ROLE_KEY` — **pending user** (dashboard → Settings → API → service_role)
- `OPENCODE_API_KEY` — **pending user** (opencode account key)

## E2E results (2026-10-25, all cleaned afterwards)

password grant 200 · projects insert 201 · owner PATCH 204 · forged user_id insert **403** ·
anon reads **0 rows** · edge fn: ready-short-circuit 200 ok/ready · fake JWT **401** gateway ·
unknown project **404** · unconfigured factory **503** with clean message.

# Phase 3 slice 5 — multi-account build pool

The build side fans out over N GitHub accounts so one account's concurrency ceiling
and secondary rate limits never cap the factory:

- **`public.factory_accounts`** — `label · owner · pat_secret_id · active · last_used_at · builds_used`.
  RLS ON with **no policies**: only the service role (worker / MCP) and the dashboard
  Table Editor can read a row. **PATs live ENCRYPTED in supabase_vault** (Phase 6) —
  the table holds only the vault secret id; plaintext never sits in a column.
- **`public.claim_factory_account()`** — atomic least-recently-used claim:
  `UPDATE … WHERE id = (SELECT … FOR UPDATE SKIP LOCKED …) RETURNING INTO` + `builds_used + 1`;
  the returned PAT is decrypted from the vault at read time (same response shape as the
  pre-vault era). Grants: execute → service_role only.
  ⚠️ plpgsql gotcha (cost us a wave): `RETURNS TABLE` out-params shadow same-named table
  columns — every reference inside must be table-aliased or it dies at runtime with
  "column reference is ambiguous".
- **Worker wiring (`scripts/worker.sh`)**: at stage 3 (after codegen) it (a) ensures the
  factory-managed row exists from the settings pair (`ensure_factory_account(owner,
  pat_secret_id)` — resurrect if deleted, never overwrite), (b) claims an account
  (PAT decrypted by the RPC), (c) runs every subsequent gh/git operation on that
  account's PAT against `claimed_owner/app-building-outputs`.
- **Secrets inventory**: per-account PAT → vault only; factory repo GH secrets are
  `OPENCODE_API_KEY` + `SUPABASE_SERVICE_ROLE_KEY` (the `FACTORY_GH_PAT` era is over —
  secret and env wiring both removed); build repos use stock `github.token`; the app
  passes nothing.
- Distribution under bursts is visible in `last_used_at` / `builds_used`.

### Factory account management — fully DB-driven (vault era)

The bootstrap account is NOT hardcoded. It is owned by a `factory_settings` pair:

| setting | meaning |
|---|---|
| `factory_owner` | GitHub username of the self-healing account — or `none` to disable the factory-managed row entirely |
| `factory_pat_secret_id` | vault secret id holding that account's PAT (encrypted at rest) |

Worker behavior every run: `ensure_factory_account(owner, pat_secret_id)` resurrects
the pair's row if deleted (NEVER overwrites an existing row; the `managed` flag is a
globally-unique invariant — pointing the factory at a new owner clears the old row's
flag), then claims via the LRU RPC.

Operator playbook (dashboard → SQL Editor, service context):

```sql
-- add a pool account (PAT goes straight into the vault, never a column)
select public.add_factory_account('new-owner', 'github_pat_…', 'account-4');

-- rotate a PAT (also re-activates a quarantined row — rotation fixes the reason)
select public.rotate_factory_account('existing-owner', 'github_pat_…');

-- disable / re-enable
update public.factory_accounts set active = false where owner = 'existing-owner';

-- inspect (no plaintext anywhere)
select owner, label, active, last_error, builds_used from public.factory_accounts;
```

- **Bad PAT pasted** → first build quarantines the row automatically (`active=false`, `last_error`) and ships on the next account; fix it with `rotate_factory_account`
- **Remove the factory-managed account** → set `factory_owner = 'none'`, then deactivate/delete the row

Verified live (2026-10-27): the legacy credential auto-promoted into the pair
(`factory_owner=Modather22222` + `factory_pat` present); a deliberately-bad PAT row was
claimed → pre-flight 401 → quarantined with `last_error="PAT rejected by GitHub (HTTP 401)…"`
within 1s → the build continued on a healthy account and shipped; final soak distribution
Modather22222 9 · modatherclacher 6 · hesab59hesba 5 across 20/20 ready apps.

## Burst test (20 parallel builds, 3 accounts) — FINAL: 20/20 shipped

Wave 4 shipped 17/20 (distribution 9/4/4); wave 5 re-fired the 3 failures — every fix
validated in the same session: Recipe Card (parameterized build.yml), Chess Clock
(fresh-codegen retry), Unit Quiz (zombie recovery). **Final: 20/20 ready,
Modather22222 10 · modatherclacher 5 · hesab59hesba 5**, all releases live on their
account's monorepo, `apk_url` per row pointing at the right account.

True cross-account distribution proven: Modather22222 9 · modatherclacher 4 · hesab59hesba 4.
First builds on fresh accounts worked end-to-end (empty-repo first push establishes main,
first-ever workflow dispatch + release). Pool counters (builds_used 18/18/18) show the LRU
claim staying perfectly balanced through all waves.

Failures → fixes (commit 8e8a20e):
1. **Rebase conflict on the shared build.yml** (Recipe Card): each worker baked its app's
   `__DART__` into the monorepo's root build.yml → a later worker's rebase hit a conflict on
   that file whenever another account-mate had pushed. Fix: build.yml carries ZERO per-app
   content — `app_dir` + `dart_name` are dispatch inputs; identical content never conflicts.
2. **Incomplete codegen with no retry** (Chess Clock): agent returned no usable project;
   worker failed immediately. Fix: wipe + one fresh codegen roll before failing.
3. **Zombie run + uncapped probe** (Unit Quiz): run stuck `in_progress` 2h+ (GitHub never
   enforced the 60-min timeout — known zombie behavior), row honestly swept by the watchdog
   cron ("Build stalled over 30 minutes — retry to re-dispatch"). Fix: smoke probe wrapped
   in `timeout 900`; exit 124 = infrastructure stall → fail fast with an honest message
   instead of hanging to the job kill. Zombie cancelled via `gh run cancel`.

Monitoring lessons (watchers, not project): `Invoke-RestMethod` 401s from this machine
while curl.exe succeeds with identical headers — watchers use curl.exe only; native-exe
stdout arrives line-split in the PowerShell pipeline and mangles pretty-printed JSON →
parse from a temp file with `Get-Content -Raw`.

Future hardening: `with_retry` burns ~8 min of backoff on unrecoverable errors
(e.g. "couldn't find remote ref main") — add a fail-fast classification of permanent
vs transient errors.

# Phase 3 slice 4 — stress test findings + monorepo build repo

## Stress test (2026-10-27): 12 parallel builds on one account

- **Codegen parallelizes perfectly** — 12 opencode agent sessions completed simultaneously,
  no auth races, all produced complete projects.
- **Wall #1 — repo-creation burst limiter**: `gh repo create` (GraphQL createRepository) refused
  with "You have created too many repositories, too quickly" ×8; backoff (15/30/60/120/240s)
  didn't clear it — the window outlives the backoff and parallel retries keep the counter hot.
- **Wall #2 — build-dispatch burst**: same family, refused ×2.
- **Architecture response — the build MONOREPO** (commit fbde491): one repo
  `app-building-outputs`, each app = `apps/<project-id>/` + per-app release tag `af-<project-id>`.
  - Zero repo creation at build time (one repo, created once) → the limiter is gone by design.
  - Worker clones (depth 1), replaces its app folder, pushes; the build workflow (one copy at the
    repo root, refreshed on every push) is dispatched with `app_dir`; polls match OUR push's
    commit SHA (unambiguous under parallel dispatches).
  - APK lands at `releases/download/af-<project-id>/app-release.apk` — per-app rolling releases.
- Wave 3 (7 failed projects, staggered 90s, monorepo pipeline) → verifying.

# Phase 3 slice 3 — real plan meters + server-enforced quota

- **Enforcement = DB trigger** (`phase3_project_quota` → `private.enforce_project_quota()`):
  BEFORE INSERT on projects, counts the user's projects in the current calendar month vs the plan
  map (free 3 / starter 10 / pro 30 / scale 100), refuses with a friendly RAISE that travels
  verbatim through PostgREST (`400 P0001 "Monthly limit reached — …"`). Service-role contexts
  bypass (uid null). Retry-friendly by design: quota is consumed at CREATION, dispatch has no gate.
- **App**: `ProfileRepository` + `profileProvider` (watches authProvider, re-fetches on sign-in);
  profile screen shows real plan + `Projects / month` meter derived from the watched projects list
  (calendar month) — demo Starter/$19 card removed.
- **Flow**: `create()` inserts first; on `ProjectLimitReached` the project renders as failed with
  the verbatim limit message and no dispatch; on offline degrade → failed with retry hint.
  `retry()` re-inserts (duplicate-key 23505 tolerated), resets worker columns, re-dispatches.
- Owner account bumped to plan=pro while billing lands (2026-10-26).
- E2E verified: 4th insert as free user → 400 + message; delete-one-and-retry semantics correct;
  all test rows cleaned.

# Phase 3 slice 2 — real agent chat (agent-chat edge function)

The planning conversation is now a real LLM; "Build this app" appears when the
MODEL decides the request is concrete enough (not canned).

```
chat screen _send()
  → history built from visible turns (greeting + streaming placeholder excluded)
  → SupabaseConfig.enabled ? AgentChatService : MockChatService   (backend-less fallback kept)
  → edge fn agent-chat: JWT → getUser → history sanitize (≤20 turns, 4k chars)
      → zen chat completions (default glm-5.3-flash paid, 60 s timeout)
      → parses trailing "PLAN: <name> | <summary>" line → {reply, plan}
  → app replays through the SAME ReplyChunk contract (TextChunk + optional PlanChunk)
```

- Function: `supabase/functions/agent-chat/index.ts` (verify_jwt on). Secret: **OPENCODE_ZEN_KEY**
  (dashboard function secrets — same place as FACTORY_GH_PAT). Optional override: FACTORY_CHAT_MODEL
  (bare zen id — the zen REST API takes bare ids; the opencode CLI takes `opencode/<id>`).

### Model economics (2026-10-26 discovery)

- OpenCode zen **free models are gated by an account-level free-usage pool** — drained, and EVERY
  key on the account returns `429 FreeUsageLimitError` (new keys under the same account share it;
  a Go subscription does NOT apply to raw REST calls — those need credit balance, `402` otherwise).
- Operating default is therefore the **paid `glm-5.3-flash`** ($0.15/1M in, $0.50/1M out — chat turn
  ≈ $0.0002, full app codegen ≈ $0.05–0.15), funded by credits on the key's account.
  - GH secret `OPENCODE_API_KEY` + Supabase secret `OPENCODE_ZEN_KEY` = the funded key.
  - Factory default `opencode/glm-5.3-flash` (commit 7d05424); chat default `glm-5.3-flash` (fn v6).
- Free keys remain valid fallbacks once a new allowance cycle starts; the app surfaces quota errors
  verbatim in chat now (raw HttpClient instead of functions.invoke, which flattens non-200 to a
  generic throw).
- Streaming feel comes from the existing streaming bubble; true SSE is a later upgrade.
- Plan proposals are in-memory only (DB stores reply text; plan re-proposal after reinstall is
  acceptable for this slice).
- Path e2e-verified (2026-10-26): valid JWT → 503 clean "not configured" (key pending),
  fake token → 401, empty history → 400. Live LLM test pending OPENCODE_ZEN_KEY.
- Data API exposure check after creation per skill note (`GRANT` if Data API didn't pick tables up).

## Client wiring

- `supabase_flutter` >= 2.x added to `pubspec.yaml`; `Supabase.initialize` in `main()`.
- `auth_repository.dart`: `signInGuest()` → `signInAnonymous()`; `signInEmail/password`, signOut,
  auth-state stream feeding go_router redirect.
- `chat_repository.dart` + `projects_repository.dart`: same method signatures the mock providers expose →
  Riverpod providers swap by config flag, app UI untouched.
- Offline/degrade: chats stay cached in `shared_preferences` rows keyed by user (relaunch after fix
  delivers persistence; the white-screen fallback path remains).

## Sequencing (with MCP after restart)

1. `list_tables`/inspect → confirm fresh project state
2. Apply SQL via `execute_sql` iteration (NOT apply_migration until stable)
3. Run advisors → fix issues → `supabase db pull` full migration when green
4. Flutter side: package + init + repos + provider swap
5. E2E: guest sign-in creates on-device account, chats persist across installs

# Phase 7 — Nightly database backup (Backblaze B2)

## Pipeline (`.github/workflows/nightly-backup.yml`)

Cron `0 3 * * *` (03:00 UTC daily) + manual dispatch. Free on the public repo:

1. `pg_dump` version-exact Postgres **17** client (docker `postgres:17-alpine`;
   the Supabase server is 17.11 — a runner pg_dump older than the server refuses).
   Connection: `DATABASE_URL` secret = the **session pooler** URI
   (`postgresql://postgres.<ref>:<pw>@aws-0-eu-west-1.pooler.supabase.com:5432/postgres`
   — runners are IPv4-only, the direct `db.<ref>` host is IPv6-only).
   Custom format (`-Fc`), `--no-owner --no-privileges`.
2. `backup.sha256` = checksum of the **UNCOMPRESSED** dump (taken before gzip).
   Verify by gunzipping first, then hashing — NOT by hashing the .gz.
3. Upload `backups/backup-YYYY-MM-DD.dump.gz` + `.sha256` via **rclone's NATIVE
   B2 backend** (`rclone config create b2 b2 account <keyId> key <key>`). The
   bucket-scoped key's **S3 layer 403s on HeadObject** (rclone does a
   HEAD-before-write) — the native API is fully proven; do not switch back to s3.
4. Retention lives in the **bucket lifecycle rule** on B2 (`backups/` prefix:
   hide after 14 days, delete 1 day later) — no cleanup code in the workflow.
5. On failure a step writes `factory_alerts(kind=backup_failed)` with the
   service role key — routed to the owner webhook by the existing
   `factory-alert-dispatch` cron within 10 minutes.

## Secrets (GitHub repo)

`DATABASE_URL`, `B2_KEY_ID`, `B2_APP_KEY`, `B2_BUCKET`, `B2_S3_ENDPOINT`
(the last two kept for reference; the native backend doesn't need the endpoint).

## B2 layout

- Bucket `app-building` (eu-central-003), **private**.
- Application key `appbuilding-backup` — bucket-scoped, capabilities
  listFiles/readFiles/writeFiles/deleteFiles only. Lifecycle rule set via
  `b2_update_bucket`. Broader account key `appbuilding` stays for dashboard use.

## First run proof (2026-10-28)

Run GREEN; bucket contains `backups/backup-2026-10-28.dump.gz` (93 104 B) +
matching sha256. Downloaded locally: gzip magic ok, decompresses to 360 728 B,
`PGDMP` custom-format header, SHA-256 **match**.

## Restore recipe (disaster recovery)

1. Fresh Supabase project (or any Postgres 17): get the session-pooler URI with
   its password.
2. `docker run --rm -v "$PWD:/out" postgres:17-alpine bash -c "gunzip -c /out/backup-<date>.dump.gz > /out/backup.dump && pg_restore -d '<URI>' --no-owner --no-privileges --clean --if-exists /out/backup.dump"`
3. Extensions/vault may warn on a non-Supabase target — Supabase-to-Supabase
   restores work as-is with `--no-owner --no-privileges`.
4. Afterwards point the app's `SUPABASE_*` dart-defines (and edge functions) at
   the new ref.

## Battle-tested gotchas (all hit and fixed today)

- rclone is **not preinstalled** on ubuntu-latest — pin 1.69.1 and copy the
  binary to `/usr/local/bin` (install step is in the workflow).
- B2 bucket-scoped keys + rclone's S3 provider = `403 Forbidden` on HeadObject
  even when the key holds readFiles - use the native `b2` backend.

# Phase 8 — Build-repo scaling (the monorepo pool)

## Decision: prune + partial clone, NOT sharding

Each pool account owns one `app-building-outputs` monorepo; every generated
app is a committed `apps/<project-id>/` tree plus a release tag `af-<id>`.
Sharding ("a repo per N apps/month") was considered and **rejected**: it
multiplies repos per account, dilutes the original reason for the monorepo
(GitHub's repo-creation burst limiter), and changes nothing about per-build
clone cost on its own. What actually grows the clone is (a) old blobs in
history and (b) stale app trees in the working copy — both are fixable in
place. Revisit only if a single working tree exceeds ~1 GB or GitHub starts
warning on repo size.

## Measured baseline (2026-11-14, before pruning)

| pool account | repo size | app dirs |
|---|---|---|
| hesab59hesba | 35,254 KB | 14 |
| Modather22222 | 38,075 KB | 24 |
| modatherclacher | 35,579 KB | 13 |

The worst *single* app dir held 62 MB across 30 blobs — legacy builds from
before the Phase 6 B2 file allowlist committed `.dart_tool`, gradle and build
outputs. Every worker full-cloned one of these monorepos per build, so the
build paid for all history of every app (including dirs whose DB rows had
since been cleaned up).

## Mechanism (`scripts/worker.sh`)

1. **Partial clone**: `git clone --filter=blob:none`. Commit/tree objects stay
   complete (so `mono_push`'s `git rebase origin/main` merge-base still
   works); history blobs are fetched lazily and never downloaded per build.
   `--depth 1` is deliberately NOT used — it breaks rebase when origin/main
   advances.
2. **Clone pruning**: `factory_settings['prune_after_days']` (default 14;
   `none` disables). For each `apps/<id>` whose **last commit touching that
   path** is older than the cutoff, delete the dir; deletions ride in the
   worker's own commit — no extra push, no extra race. Git-age (not DB-age)
   makes it orphan-proof (dirs with deleted rows still prune) and retry-aware
   (a retry push refreshes the path's date). Safe because the pipeline never
   re-reads committed sources: retries re-generate from the DB row and the
   APK lives in the release tag; the deleted blobs remain in git history as
   the audit trail.
3. **Jittered retry ladder**: `with_retry` waits 15/30/60/120/240 s ±20%
   (`awk srand(RANDOM*$$)`) so parallel workers' retries desynchronize
   instead of re-tripping GitHub's secondary limiter in unison. The
   structural-error fast-fail classification is unchanged.

## Bounds after the change

- Working tree ≈ (builds per retention window) × (~30 KB post-B2 sources)
  — bounded by build RATE, not by total builds ever shipped.
- Clone payload ≈ current tree blobs + all commit/tree metadata — independent
  of how many historical app sources the repo has accumulated.
- Owner tuning: set `prune_after_days` in `factory_settings` (e.g. 30 for a
  longer debugging window, `none` to disable).

# Chat <-> apps bridge (no implementation jargon in the app)

- `projects.chat_id` and `messages.project_id` (additive, indexed) link the
  plan message, the build and the originating chat thread. The app sets both
  when the user confirms a plan; the bubble becomes "View your app".
- On success the worker writes one idempotent `messages` row
  (`build-ok-<project_id>`, role `assistant`) into that thread with plain
  language — it becomes part of the agent's history, so the next turn knows
  the build finished. Best-effort: messaging can never fail a shipped build.
  Failure notifications are intentionally not posted yet (follow-up).
- The agent gets live status without an edge-function deploy: the chat screen
  injects a compact digest of `projectsProvider` (name + ready/making/needs
  another try) as the first history turn, with explicit instructions to
  answer status questions truthfully and never name internal tools.
- `MessagesState` merges new rows every 15 s while a thread is open, so the
  completion note appears without a restart.
- **Copy policy**: users never see tool/repository/runner/SDK names, raw
  statuses or URLs. `lib/core/utils/friendly_copy.dart` is the display
  boundary (`friendlyError`, `friendlyAgentText`); all visible strings were
  rewritten in plain language. Backend diagnostics stay in the run logs and
  this document — never on screen.

# Quota enforcement (hardened 2026-12-11)

`private.enforce_project_quota()` now **raises** when a user is at their
monthly cap (free 3, starter 10, pro 30, scale 100, unlimited = no cap)
instead of mutating the row to `refused` and returning it. The old behaviour
let the INSERT succeed and the worker later overwrite status to `ready`,
which is how a free-plan account ended up with 4+ shipped apps. A second
trigger (`projects_refused_guard`) prevents an anonymous client from
clearing `refused` on a refused row (that freed a slot for another build).
Live probe with the affected free user's JWT claims: 4th insert rejected with
"Monthly limit reached — 3 projects per month on Free", refused-reset
rejected. Service-role writes still bypass by design (owner/test tooling).

# Changing an existing app (versions)

`projects.parent_project_id` links a rebuilt app to its previous version;
`projects.chat_id` links every build to the thread that started it.
"Change this app" on the detail screen opens that chat with `?source=<id>`;
the agent receives the original scope, and the confirmed plan creates a new
row with a combined prompt and the parent link. Each version gets its own
release tag and APK. Edits consume monthly quota like any other build.

# Rich chat replies

`flutter_markdown_plus` renders completed assistant replies as selectable
GFM (`MarkdownBody`, theme style sheet, https-only link taps). Streaming
replies stay plain text until complete. Each reply has Copy and Try again
(regenerate last user turn, no duplicate message) actions.

# Detail-screen regression (2026-12-07)

A freshly started build can briefly be absent from the detail screen while
the list catches up. The screen now shows a friendly "Getting your app
ready…" state with a route back to Apps instead of "doesn't exist".
`projectByIdProvider` is keep-alive (not autoDispose) so pushing the detail
route immediately after `create()` never re-creates the lookup against a
stale list. Locked by widget + provider tests in `test/build_bridge_test.dart`.
