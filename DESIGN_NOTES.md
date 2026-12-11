# DESIGN_NOTES.md — app-wide design system

## Direction (locked 2026-12-11)

- **Mode:** Crafted Utility (an app-making tool people check in on, not a
  dashboard for engineers). **Platform soul:** Material 3 Expressive.
- **Palette:** existing `AppTokens` (Field-palette fork, indigo `#6366F1`
  brand, contrast-safe per-mode status inks). Dark mode is a semantic
  override, never an inversion. No purple→blue hero wash (anti-slop U1).
- **Type:** app theme's display/body scale, headline weight 700 with tight
  tracking; body never below 14px; 135% text scale must hold.
- **Layout:** Stack & Card. Gutter 16, card gap 12, section gap 32, card
  radius 20, sheet radius 28. Generous breathing room over decoration.

## User preference (important)

The owner asked for **simple, comfortable, spacious, not complex** screens.
When in doubt: remove an element, add space, keep one clear next action.
No nested cards, no gradient washes, no decorative animation loops, no
emoji-as-icon, no em dashes in visible copy.

## Shared primitives (`lib/core/theme/ui.dart`)

- `AppIconTile` — tinted squircle icon tile (no glass on content).
- `AppOverline` — labelled section kicker.
- `AppStateView` — designed zero state: icon → headline → one sentence →
  one full-width CTA, with an optional ghost preview of the populated list.
- `AppPrimaryAction` — full-width thumb-zone button (48dp+).

## Per-screen roles

| Screen | Layout | Primary action | Empty / waiting state |
|---|---|---|---|
| Onboarding | 2-page value flow, page dots, sticky full-width CTA | Next / Get started | Not applicable |
| Auth | Soft hero + segmented toggle + form | Full-width submit | Friendly errors only |
| Chats | Card list with status + chevron | Extended FAB (New chat) | `AppStateView` + ghost rows |
| Chat | Message stack, suggestion chips, bottom composer | Send in bottom bar | Suggestion pane with chips |
| Apps | Card list, status pill, progress line | Extended FAB (New app) | `AppStateView` + ghost cards |
| Build detail | Status hero + one support card | Sticky bottom bar | "Getting your app ready" |
| Profile | Identity hero, plan card, grouped settings | Theme sheet / Sign out | n/a |

## Signature element

Build detail screen: a **determinate progress ring** that eases forward
(600 ms `easeOut`) when the app advances, next to a status pill with an icon
and label (never colour alone). One animation, paired with a light/medium
haptic on the primary action. No CI-style stage timeline, no run numbers.

## Copy policy (hard rule)

Users never see tool names, repositories, runners, SDK names, raw statuses
or URLs. `lib/core/utils/friendly_copy.dart` is the display boundary:
`friendlyError` maps backend text to plain language with a safe fallback;
`friendlyAgentText` quietly scrubs streamed agent replies. New visible copy
uses short, warm sentences, no em dashes, no jargon.

## Chat surface (enhanced 2026-12-11)

- Assistant replies render as selectable Markdown via
  `flutter_markdown_plus` (`MarkdownBody`, GFM, style sheet from theme).
  Streaming replies stay plain text until complete so partial syntax does
  not flicker. Links are only opened for `https` URLs with a real host.
- Per-reply actions: **Copy** and **Try again** (regenerate the last user
  turn without adding a duplicate message). Actions use `Wrap` so they
  reflow at 135% text scale instead of overflowing the bubble.
- "Change this app" on a ready app opens the originating chat with the app's
  scope; the resulting build is a linked new version (`parent_project_id`).

## Verification gates

- `flutter test`: 44 tests, including `contrast_test` (WCAG AA status inks)
  and `dynamic_type_test` (135% text scale on the main screens).
- `build_bridge_test.dart`: provider + real-shell navigation regression for
  the "just started build" detail screen, digest, friendly copy, completion
  note mapping.
- Anti-slop self-check: no glass on cards, no cards-in-cards, no top-only
  CTAs, touch targets ≥48dp, all text readable at 135%.
