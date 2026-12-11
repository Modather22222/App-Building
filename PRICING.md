# Pricing validation

## Current tiers (enforced in `private.enforce_project_quota`, per calendar month)

| Plan | Monthly apps |
|---|---|
| Free | 3 |
| Starter | 10 |
| Pro | 30 |
| Scale | 100 |
| Unlimited | No cap |

The limit is a hard database rejection on insert. Refused attempts are not
builds, cannot be retried to free a slot, and never dispatch the worker
(validated live 2026-12-11 against a free account that had exceeded 3).

## Evidence available (as of 2026-12-11)

Live funnel view (rolling 30 days):

| Stage | Users |
|---|---|
| Signups | 0 |
| Chatted | 1 |
| Planned | 1 |
| Built | 1 |
| Downloaded | 1 |

`funnel_events`: 15 download events lifetime. That is not enough traffic to
validate price sensitivity, tier mix, or conversion. **These tiers are
provisional and deliberately generous at the free end** so the beta can grow;
do not tune prices from this sample.

## Validation plan (when traffic exists)

1. Track the funnel stages above by week, not by day (small N).
2. Cohort by plan after the upgrade flow ships; compare build completion and
   download rate per tier.
3. Ask beta users directly (support channel in `BETA.md`) what they would pay
   before changing the numbers.
4. Guardrail: a free user who hits the cap should see the limit message and
   retain all existing builds; never gate downloads of already shipped apps.

## Launch decision

Keep the tier table unchanged for the Play beta. Revisit only after ≥100
signups and ≥30 completed builds with recorded plan attribution.
