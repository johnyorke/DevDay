# DevDay

A native macOS app for sequencing an engineer’s day: one flat, ranked inbox where the top item is what to do next.

Built with SwiftUI, targeting macOS 27.2.

## What’s implemented

- **One ranked list** with source icon, title, due date, “Waiting on you” badge, own-PR “waiting N days” label, and red CI-failure flag.
- **Ranking rules**: due today/overdue floats to the top; items blocking other people (PR review requests, waiting Slack DMs) rank higher; own open PRs sit low until CI fails or an unaddressed review comment arrives; undated items stay in arrival order.
- **Drag to reorder**: dropping a row asks whether to update its due date to match the new position.
- **Completion and auto-resolving**: toolbar/context-menu/Cmd-↩ completion, undo toast, permanent Completed view with timestamps, restore, and auto-resolution for submitted reviews, merged/closed PRs, resolved Linear issues, and answered Slack DMs.
- **Detail pane**:
  - GitHub and manual URLs load in an embedded `WKWebView`.
  - Linear issues render natively from the issue title/description; Linear URLs (`linear://` and `linear.app`) are never opened, to avoid triggering the system App Store search prompt.
  - Slack messages and threads render natively from the API with an “Open in Slack” button.
  - Manual items without a URL get a notes editor; manual items can be edited.
- **Manual to-dos** with title, optional due date, notes, URL, and source label.
- **On-device text interpretation** using Apple’s Foundation Models framework: loose text like “review Sam’s design doc tomorrow” fills editable fields (title, due date, source, URL).
- **URL scheme** `inbox://add?...`:
  - Structured: `inbox://add?title=Send%20release%20notes&due=today&notes=after%20standup&url=https://example.com&source=Claude%20Code`
  - Loose text: `inbox://add?title=review%20Sam%27s%20design%20doc%20tomorrow` (interpreted on-device when only `title`/`text` is supplied).
- **Integrations with Keychain-stored tokens**:
  - GitHub: review requests, own open PRs, check runs/statuses, review comments/reviews, commits, and open/merged state.
  - Linear: issues assigned to the viewer that are not completed/canceled.
  - Slack: waiting DMs and @-mentions via `search.messages`; thread rendering via `conversations.replies`.
- **Background refresh** every minute, whenever the app becomes focused, plus manual refresh (⌘R).

## Build and run

1. Open `DevDay.xcodeproj` in Xcode.
2. Run the `DevDay` scheme (My Mac).

Or from the command line:

```sh
xcodebuild -project DevDay.xcodeproj -scheme DevDay -configuration Debug \
  -destination 'platform=macOS' build
```

The bundle defines the `inbox` URL scheme. For command-line testing from a non-`/Applications` build, LaunchServices may need registration:

```sh
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /path/to/DevDay.app
open 'inbox://add?title=Send%20release%20notes&due=today&source=Terminal'
```

## Tokens

Open **Settings** (⌘,) and paste personal tokens. They are stored in the macOS Keychain under service `com.devday.app.tokens`.

- **GitHub**: classic token with `repo` scope, or fine-grained token with read access to pull requests, checks, and commit statuses.
- **Linear**: personal API key with read access to assigned issues.
- **Slack**: user token (`xoxp-…`) with `im:history`, `im:read`, `users:read`, and `search:read` for @-mentions. A bot token can cover DMs but not `search.messages`.

On-device interpretation requires Apple Intelligence / Foundation Models to be available; otherwise the app shows the system reason and leaves manual fields editable.

## Layout

- `DevDay/Models` — item model, ranking, persistence, app state.
- `DevDay/Services` — GitHub, Linear, Slack, Keychain, text interpretation, persistence.
- `DevDay/Views` — split view, rows, detail panes, add/edit sheet, settings.
- `DevDay/Utilities` — date parsing/formatting.
- `Config` — `Info.plist` (URL scheme) and sandbox entitlements (network client).

## Not included yet (per spec)

- Calendar/meetings and on-call alerts.
- User-configurable ranking rules.
- Slack replies in threads the user started.
- OAuth flows.
- Search/archiving in Completed.
