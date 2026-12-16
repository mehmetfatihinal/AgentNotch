# AgentNotch — Agent Context & Engineering Guide

Native macOS 26 (Tahoe) Liquid Glass notch & menu bar HUD for AI coding agents (**Antigravity / Gemini**, **Claude Code**, **OpenAI Codex**). All user-facing UI strings, labels, tooltips, and notifications are in **Turkish**.

## Build, Test & Deploy (CLT-Only Environment)

This machine uses Swift Command Line Tools without `Xcode.app` (`xcodebuild`, `XCTest`, and Swift `Testing` are unavailable).

```bash
# Run unit tests (24 tests, keep 0 compiler warnings)
swift run AgentNotchSelfTests

# Build & ad-hoc sign build/AgentNotch.app (also builds AppIcon.icns)
./scripts/build-app.sh

# Update ~/.local/share/agentnotch/bridge.py and non-destructive CLI hooks
./build/AgentNotch.app/Contents/MacOS/AgentNotch --install-bridges

# Deploy to /Applications and relaunch
pkill -x AgentNotch || true && sleep 0.5
rm -rf /Applications/AgentNotch.app
ditto build/AgentNotch.app /Applications/AgentNotch.app
codesign --verify --deep --strict /Applications/AgentNotch.app
open /Applications/AgentNotch.app

# Package compressed DMG + SHA-256 for GitHub Releases
./scripts/release.sh <version>
```

> **Note when running inside `agy`:** While `/Applications/AgentNotch.app` is running with `notchApprovalEnabled = true`, each `run_command` call triggers the live Notch approval prompt (`approval.sock`). Batch shell commands cleanly to minimize interruptions.

## Architecture Map

- `Sources/AgentNotchCore/` — Platform-agnostic core library (`Foundation`, `Security`, `CoreGraphics`):
  - `Models/AgentUsage.swift`: `AgentKind`, `ProviderState`, `ActivityPhase` (`idle`, `thinking`, `usingTool`, `waitingApproval`, `askingQuestion`, `completed`), `AgentSessionInfo`, `SessionGitStatus`, `ToolApprovalRequest`, `AppPreferences` (must stay backward-compatible in `init(from:)`).
  - `Providers/`: `GeminiProvider` (`agy usage --json` + OAuth/API fallback), `ClaudeProvider` (`statusLine` + hooks + local JSONL + opt-in Keychain OAuth), `CodexProvider` (`wham/usage` + rollout JSONL), `UsageCoordinator` (`@MainActor @Observable` central state).
  - `Storage/`: `HookBridgeManager` (embedded `bridge.py` + non-destructive hook installers + parsers), `ApprovalServer` (`0600` POSIX `AF_UNIX` server at `~/.cache/agentnotch/approval.sock`), `UsageAnalyticsScanner` (7-day local transcript analytics & cost estimates), `QuotaHistoryStore`, `KeychainStore`.
  - `Utilities/`: `NotchGeometry`, `AlertEvaluator`, `GitStatusInspector`, `DevServerScanner`, `TurkishFormatters`.
- `Sources/AgentNotch/` — SwiftUI + AppKit Tahoe Liquid Glass UI:
  - `AgentNotchMain.swift`: Synchronous `@MainActor static func main()`, `--install-bridges`, `--probe-only`, `AppDelegate`.
  - `Window/`: `NotchPanel` (`.nonactivatingPanel`, `canBecomeKey = true`, `FirstMouseHostingView`, `NotchTrackingContainerView`), `NotchWindowController` (fixed transparent `496×640` canvas, dynamic `activeHitRect`, hover/click/key monitors), `MenuBarController`.
  - `Views/`: `NotchRootView` (`computeExpandedHeight` is the single source of truth shared with `NotchWindowController`), `ProviderCardView`, `ApprovalBannerView`, `QuestionBannerView`, `SessionsSectionView`, `AnalyticsView`, `DevServersView`, `SettingsView`, `ThinkingDotsLottieView`, `QuotaBarView`, `QuotaSparklineView`.
  - `System/`: `GlobalHotkeyManager` (Carbon `RegisterEventHotKey` for HUD toggle + dynamic banner hotkeys `⌥↵`/`⌥⇧↵`/`⌥⌫`/`⌥⇧T`), `NotificationManager`, `LaunchAtLoginManager`.
  - `Theme/AgentTheme.swift`: `NotchShellShape` (G2-continuous cubic Bézier shoulders), `AntigravityLogoShape` & `AntigravityLogoView` (official 4-color Google Antigravity vector), `HealthTone`.
- `Sources/AgentNotchSelfTests/main.swift` — Standalone 24-test suite. Keep `Tests/AgentNotchTests/` compatible for Xcode users.
- `scripts/` & `Casks/agentnotch.rb` — Build, icon rendering, DMG release, one-line installer, and Homebrew Cask.

## Critical Invariants

1. **Single-Canvas Notch Geometry:** Never animate `panel.setFrame` on expand/collapse. Update `panel.ignoresMouseEvents` and `containerView.activeHitRect` (AppKit bottom-left coordinates) via `syncInteractionGeometry()`. Keep `NotchRootView` and `NotchWindowController` banner/HUD dimensions identical.
2. **Synchronous `AppDelegate` Entry:** Never change `main()` to `async`; `await MainActor.run { app.run() }` deadlocks Swift's `MainActor` executor.
3. **Fail-Open Hook Safety:** `ApprovalServer` and `bridge.py` must always fail open (`passthrough` / `{}`) on shutdown, crash, disable, or 90s timeout. Never intercept interactive question tools (`ask_question`, `AskUserQuestion`) on the approval socket.
4. **Non-Destructive Hook Installs:** Preserve existing user hooks (`cbm-code-discovery-gate` in `~/.claude/settings.json`, `app.agentpeek` in `~/.gemini/config/hooks.json`) and custom `statusLine` configs.
5. **Security & Privacy:** Never commit personal paths, tokens, or `build/` artifacts. Keep Claude Keychain OAuth opt-in, `approval.sock` at `0600`, `UNUserNotificationCenter` guarded by `.app` bundle check, and redact sensitive content when `privacyModeEnabled == true`.
6. **Low Idle Power:** Pause `ThinkingDotsLottieView` and `TimelineView` whenever the relevant view is collapsed or not visible.

## Planned Backlog (User-Deferred)

- **Notch Notification Hub (WhatsApp & Web Sites):**
  1. *Layer 1 (no macOS system permissions):* Token-authenticated local HTTP inbox (`127.0.0.1`) + lightweight Chrome/Arc/Brave extension forwarding allowlisted site `Notification` API events (WhatsApp Web, Gmail, Discord, custom web apps) and Apple Shortcuts/webhook alerts to a notch toast & history feed with click-to-tab.
  2. *Layer 2 (optional Accessibility permission):* `AXObserver` mirror on macOS `NotificationCenter` banners for WhatsApp Desktop, Safari Web Push, and allowlisted macOS apps, integrated with Privacy Mode.
