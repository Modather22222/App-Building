# Play Store launch packet

Status: **ready to submit by the owner**. CI already produces a signed AAB:
`.github/workflows/android-arm64.yml` decodes the upload keystore from repo
secrets, builds `app-release.aab` and uploads it to the rolling
`latest-build` GitHub release on every push to `main`. This repository has no
Play Console credentials, so submission itself remains a dashboard step.

## Listing copy

- **Title:** App Building — AI App Maker
- **Short description (80 chars):** Describe an app in chat. Get a real Flutter MVP with an install file.
- **Long description:**
  Tell our helper what you have in mind. It asks the right questions, scopes
  the screens and features, and then makes a real app you can install and try.
  Follow every build from your Apps screen, download your file when it is
  ready, and come back to chat whenever you want to change it. No coding, no
  setup, no accounts to juggle beyond your sign-in.

## Screenshot checklist (Material 3, 135% text scale)

1. Chat with a scoped plan and a Markdown reply.
2. App status screen: progress ring, "Getting your app ready" shimmer.
3. Apps list with status and download action.
4. Profile with plan usage.

## Data safety (matches PRIVACY.md)

| Data | Collected | Purpose | Shared? |
|---|---|---|---|
| Email, display name | Yes | Sign-in, plan | No |
| Chat messages, app ideas | Yes | Make the app you asked for | No |
| Generated sources, build status | Yes | Build and deliver your file | No |
| Crash/error events | Yes (Sentry) | Fix failures | No |

No advertising SDKs, no third-party data sales, no tracking across apps.
Deletion: account deletion removes user rows; audit rows are retained without
personal content by design (see PRIVACY.md).

## Release steps

1. Download `build/app/outputs/bundle/release/app-release.aab` from the
   latest successful "Android arm64 APK" run (artifact or `latest-build`).
2. Play Console → Create release → upload AAB → roll out to beta first.
3. Paste the hosted privacy policy URL (`PRIVACY.md`).
4. Complete the data-safety form from the table above.
5. Add the four screenshots, set pricing from `PRICING.md` (provisional).
6. Monitor `STATUS.md` and `BETA.md` feedback during rollout.
