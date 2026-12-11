# MemosKit

A Swift SDK for the [Memos](https://usememos.com) REST API.

- Targets **Memos 26.10+** (the `/api/...` routes; the old `/api/v1` API was removed in 26.10).
- Foundation only: iOS 15+, macOS 12+, tvOS 15+, watchOS 8+, visionOS 1+, and Linux.
- Swift 6, fully `Sendable`, `async`/`await`.

## Installation

```swift
.package(url: "https://github.com/missuo/Memosu.git", branch: "main")
// target dependency:
.product(name: "MemosKit", package: "Memosu")
```

Or add the `MemosKit` folder as a local package.

## Usage

```swift
import MemosKit

let client = MemosClient(baseURL: URL(string: "https://memos.example.com")!,
                         token: "memos_pat_...")

// Who am I?
let me = try await client.currentUser()

// Timeline: top-level memos, pinned first, newest first
let page = try await client.listMemos(.timeline(pageSize: 20))

// Filters compose with && and ||
let work = try await client.listMemos(MemoQuery(filter: .topLevel && .tag("work") && .contentContains("roadmap")))

// Every memo, paging automatically
for try await memo in client.allMemos(.timeline()) { print(memo.snippet) }

// Create, update, delete
let memo = try await client.createMemo(NewMemo(content: "Hello #memos", visibility: .private))
_ = try await client.updateMemo(memo.name, MemoUpdate(pinned: true))   // update mask is built for you
_ = try await client.archive(memo.name)
try await client.deleteMemo(memo.name)

// Attachments
let file = try await client.createAttachment(NewAttachment(filename: "a.jpg", type: "image/jpeg", content: jpegData))
_ = try await client.createMemo(NewMemo(content: "Photo", attachments: [file.name]))
let thumbURL = client.fileURL(for: file, thumbnail: true)   // fetch with client.authorizedRequest(for:)

// Comments & reactions
_ = try await client.createComment(on: memo.name, content: "Nice")
let comments = try await client.comments(on: memo.name)
_ = try await client.react(to: memo.name, with: "👍")

// Stats (counts, tags, heatmap timestamps)
let stats = try await client.userStats(me.name)
```

### Signing in with a password

Password sign-in returns a short-lived token. For apps, exchange it for a personal access token once:

```swift
let anonymous = MemosClient(baseURL: url)
let (client, user) = try await anonymous.signInForPersonalAccessToken(username: "alice", password: "…",
                                                                       tokenDescription: "My App")
// Store client.token (memos_pat_…) in the Keychain.
```

### Errors

Every call throws `MemosError`: `.unauthorized`, `.forbidden`, `.notFound`, `.unsupportedServer`
(the server is older than 26.10), `.server(status:code:message:)`, `.decoding`, and so on.

### Escape hatch

Endpoints without a typed wrapper can be called directly:

```swift
struct Views: Decodable { var memoViews: [MyView]? }
let views: Views = try await client.send("GET", "api/\(me.name)/views")
```

## Tests

```sh
swift test
# Read-only checks against a real server:
MEMOS_URL=https://memos.example.com MEMOS_TOKEN=memos_pat_... swift test --filter LiveTests
```

## License

MIT. See [LICENSE](LICENSE). This applies to MemosKit only; the Memosu app in the parent
repository has its own license.
