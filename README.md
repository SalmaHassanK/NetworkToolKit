# NetworkToolKit

A lightweight iOS library that lets you inspect, debug, and export your app's network traffic — all from inside the app itself, with no extra tools required.

<p align="center">
  <img src="docs/demo.gif" width="320" alt="Demo app: running requests, then browsing a primary and fallback chain in the inspector">
</p>

---

## What it does

NetworkToolKit records the HTTP requests you send through it and presents them in a built-in inspector panel. You can see request headers, response bodies, status codes, timing, and how multi-step flows (retries, fallbacks) chain together.

Recording is **off by default**: nothing is captured until your app calls `enable()`.

> **Do not enable it in production builds.** The inspector records headers (including authorization tokens) and payloads, and lets the person holding the device export them. The library does not detect how the app was distributed, so your app decides where to call `enable()`.

---

## Requirements

- iOS 13+
- Swift 5.9+ (Xcode 15+)
- Swift Package Manager

---

## Installation

In Xcode choose **File → Add Package Dependencies…** and enter:

```
https://github.com/SalmaHassanK/NetworkToolKit.git
```

Or add it to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/SalmaHassanK/NetworkToolKit.git", from: "2.1.0")
],
targets: [
    .target(name: "YourTarget", dependencies: ["NetworkToolKit"])
]
```

---

## Setup

Enable the inspector once at app startup, before your network stack is created:

```swift
import NetworkToolKit

// In AppDelegate.application(_:didFinishLaunchingWithOptions:)
#if DEBUG
NetworkInspector.shared.enable(
    uiConfiguration: .init(
        environment: "Staging",
        exportFormats: [.plainText, .markdown]
    )
)
#endif
```

Then create your `URLSession` through the inspector. Call `enable()` first: while the inspector is disabled, `makeSession` returns a plain `URLSession`. Your configuration (headers, timeouts, cookies, custom protocol classes) is used for the tracked requests.

```swift
let session = NetworkInspector.shared.makeSession(configuration: .default)
```

---

## Making requests

Use the `inspection:` variant of `dataTask` for the requests you want to see. The tag labels the request in the inspector:

```swift
let task = session.dataTask(with: request, inspection: .init(tag: "/login")) { data, response, error in
    // handle response
}
task.resume()
```

---

## Viewing the inspector

Present the built-in panel from any debug menu or button:

```swift
let panel = UINavigationController(rootViewController: NetworkInspector.shared.viewController())
present(panel, animated: true)
```

You can browse all recorded requests, inspect headers and payloads, and export logs as plain text or Markdown.

---

## Multi-step flows

If a single user action triggers multiple requests (a primary call followed by a fallback, for example), you can group them under one correlation ID. The inspector shows them as a single chain so you can follow the full lifecycle in one place.

```swift
let id = UUID().uuidString

// First attempt
session.dataTask(with: primaryRequest, inspection: .init(correlationId: id, tag: "profile", mode: .async { attempt in
    attempt.statusCode == 200  // return true when the flow is complete
})) { data, response, error in
    // decide whether to call the fallback
}.resume()

// Fallback — same ID, same chain
session.dataTask(with: fallbackRequest, inspection: .init(correlationId: id, tag: "profile")) { data, response, error in
    // handle response
}.resume()
```

---

## Export

From the inspector panel, you can export a full log of recorded sessions as:

- **Plain text** — easy to paste into a bug report
- **Markdown** — renders cleanly in GitHub issues or Notion

Choose which ones appear with `exportFormats`.

### Custom formats

Conform to `NetworkLogExporter` to add your own format. It is listed in the share picker after the built-in ones.

```swift
struct CSVExporter: NetworkLogExporter {
    let displayTitle = "CSV (.csv)"

    // Called on a background queue.
    func export(_ chains: [ExportableChain], context: ExportContext) throws -> ExportArtifact {
        let rows = chains.flatMap { chain in
            chain.attempts.map { "\(chain.tag),\($0.method),\($0.url),\($0.statusCode ?? 0)" }
        }
        return .file(name: "network-logs.csv", contents: Data(rows.joined(separator: "\n").utf8))
    }
}

NetworkInspector.shared.enable(
    uiConfiguration: .init(customExporters: [CSVExporter()])
)
```

Return `.directory(url)` instead to share a folder of files; the library zips it. The CSV above is deliberately minimal and does not escape commas.

---

## Limitations

- Only requests issued with `dataTask(with:inspection:)` are recorded.
- Authentication challenges and redirects are passed to the session delegate given to
  `makeSession`. The session and task arguments it receives belong to the inspector's
  internal session, not yours. Per-task delegates are not consulted. These callbacks run on the
  inspector's own queue, not your session's `delegateQueue`.
- Headers, including `Authorization` and `Cookie`, and bodies are recorded and exported
  as they are. Treat shared logs as secrets.
- Each recorded body is cut at 1 MB. Change this with
  `NetworkInspectorConfiguration(maxBodyBytes:)`.

---

## Demo app

Open `DemoApp/DemoApp/DemoApp.xcodeproj` and run the `DemoApp` scheme. It answers requests locally by default, so it works offline.

---

## Upgrading from 1.x

- CocoaPods is no longer supported. Remove `pod 'NetworkToolKit'` and add the Swift package.
- `ExportFormat` now contains only `.plainText` and `.markdown`. Provide any other format with `NetworkLogExporter`.
- `makeSession` and `dataTask(with:inspection:)` do nothing extra while the inspector is disabled.

---

## License

MIT
