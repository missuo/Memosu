# Memosu

A native iOS / iPadOS client for [Memos](https://usememos.com), written 100% in UIKit (no SwiftUI).

Requires a Memos server **26.10 or newer**. Those releases removed the old `/api/v1` API, which is why
older clients stopped loading memos and could no longer sign in.

## Features

- Timeline with Markdown rendering: headings, lists, quotes, code, links, and tappable `#tags` and checklists
- Image grid with a zoomable viewer, file attachments opened with Quick Look
- Composer: tags, checklist, attachments (photos, camera, files), formatting, visibility, drafts
- Memo detail with comments and emoji reactions
- Pin, edit, archive, restore, delete, change visibility, share; swipe actions and context menus
- Search, tag filtering, Explore (public and protected memos), Archive, Resources
- Sidebar with profile, stats and an activity heatmap; iPad split view
- Multiple accounts. Sign in with an access token or a password (which creates a token for the device).
  Tokens are stored in the Keychain and can sync to your other devices through iCloud Keychain.
- Avatars and images are cached on disk, so they don't download again on every launch
- English and Simplified Chinese

## Project layout

```
Memosu/          the app (UIKit)
MemosKit/        Swift package: the Memos API SDK, reusable by other apps (see MemosKit/README.md)
project.yml      XcodeGen spec; Memosu.xcodeproj is generated from it
```

## Credits

Icons are [Fluent UI System Icons](https://github.com/microsoft/fluentui-system-icons) by Microsoft,
used under the MIT License (see `Memosu/Resources/FluentIcons-LICENSE.txt`).

## Building

Open `Memosu.xcodeproj` in Xcode and run the `Memosu` scheme. After you change `project.yml`, run
`xcodegen generate` to regenerate the project.

### Debug launch hooks

Debug builds read these environment variables, which is handy for simulator testing:

| Variable | Effect |
| --- | --- |
| `MEMOSU_DEBUG_HOST`, `MEMOSU_DEBUG_TOKEN` | Sign in without the login screen |
| `MEMOSU_DEBUG_SCREEN` | Open `compose`, `detail`, `settings`, `resources`, `explore`, `archived` or `sidebar` |
| `MEMOSU_DEBUG_RESET=1` | Remove all saved accounts |
| `MEMOSU_DEBUG_PREFILL_TOKEN` | Prefill the access token field on the login screen |

```sh
SIMCTL_CHILD_MEMOSU_DEBUG_HOST=https://memos.example.com \
SIMCTL_CHILD_MEMOSU_DEBUG_TOKEN=memos_pat_... \
xcrun simctl launch booted me.missuo.Memosu
```

## License

Memosu is source-available under the [PolyForm Noncommercial License 1.0.0](LICENSE.md): you can
read, build, change and share it for any noncommercial purpose, but not sell it or use it
commercially. The App Store version is the official build.

[MemosKit](MemosKit) is separately licensed under the [MIT License](MemosKit/LICENSE), so you can use
the SDK in any app, commercial or not.

---

Made with [AirBuild](https://air.build/?utm_source=made-with-airbuild&utm_medium=github).
