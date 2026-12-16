<p align="center">
  <img src="assets/icon.png" alt="AgentNotch Icon" width="128" height="128" />
</p>

<h1 align="center">AgentNotch</h1>

<p align="center">
  <strong>Native macOS 26 (Tahoe) Liquid Glass notch & menu bar HUD for AI coding agents.</strong><br/>
  Monitor live quotas, track multiple concurrent terminal sessions, inspect per-turn token usage, and approve tool calls straight from your MacBook notch.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26%20Tahoe-000000?logo=apple&logoColor=white" alt="macOS 26 Tahoe" />
  <img src="https://img.shields.io/badge/Swift-6.2+-F05138?logo=swift&logoColor=white" alt="Swift 6.2+" />
  <img src="https://img.shields.io/badge/UI-Liquid%20Glass-0A84FF" alt="Liquid Glass" />
  <img src="https://img.shields.io/badge/License-MIT-34C759" alt="MIT License" />
</p>

<p align="center">
  <a href="#features">Features</a> •
  <a href="#installation">Installation</a> •
  <a href="#architecture">Architecture</a> •
  <a href="#security--privacy">Security</a> •
  <a href="#türkçe-özet">🇹🇷 Türkçe Özet</a>
</p>

---

## Features

### Native Liquid Glass Notch HUD
- **120fps Single-Canvas Morphing:** Smooth spring transitions between the pure-black collapsed MacBook notch ears and the translucent Liquid Glass expanded panel using Apple-style G2-continuous cubic Bézier shoulders (`NotchShellShape`).
- **Seamless Hardware Integration:** Collapsed left and right ears sit flush against the physical camera housing in pure black, melting smoothly into frosted Liquid Glass downward when expanded. Automatically adapts to non-notch and external displays.
- **Full Settings Studio:** Live sliders and controls across 4 tabs (`Görünüm`, `Davranış`, `Bildirim`, `Ajanlar`) for glass darkness, top shoulder & bottom corner radii, rim glow, HUD width, animation physics, hover delays, 3-dot thinking theme/speed/scale, and visible agents.

### Multi-Agent Quota Monitoring
| Agent | Primary Data Source | Fallback / Optional |
| :--- | :--- | :--- |
| **Antigravity / Gemini** | Live `agy usage --json` (5-hour & weekly windows for Gemini and Claude/GPT pools) | Gemini CLI OAuth / Keychain API key |
| **Claude Code** | Non-destructive official `statusLine` + hooks bridge (`~/.claude/settings.json`) | Local JSONL logs, opt-in Keychain OAuth, API key |
| **OpenAI Codex** | Live OAuth usage endpoint (`chatgpt.com/backend-api/wham/usage`) | Local rollout JSONL logs, API key |

- **Configurable Right Ear:** Display 5-hour remaining %, weekly remaining %, reset countdown, or hide completely.
- **Burn Rate Sparkline:** Tracks local quota history (`QuotaHistoryStore`) and estimates hourly burn rate & time-to-empty with automatic reset-window segmentation.

### Live Turn Activity, Question Alerts & Notch-Fused Token Peek
- **Left Ear Activity Indicator:** Displays a custom animated 3-dot thinking indicator while an agent reasons or runs tools, switches to an emerald checkmark upon completion, pulses an amber shield when waiting for approval, and pulses an indigo `?` speech bubble whenever an agent asks you a question.
- **Agent Question Banner (`ask_question` / `AskUserQuestion` / Trailing `?`):** Immediately stops showing the "working" dots when an agent asks a question, pops an actionable **"\<Agent\> soru soruyor"** Liquid Glass banner with the question preview and a one-click **Yanıtla** jump-to-terminal button, and fires a macOS notification + chime so you never sit waiting while the agent waits for you.
- **Zero-Gap Token Peek Tongue:** Slides smoothly out from underneath the notch when a turn completes, showing per-turn token burn (`🔥`) and elapsed duration (`⏱`) parsed from CLI transcripts.

### Interactive Notch Tool Approval (`PreToolUse`)
- Intercepts configured CLI tool calls directly from `PreToolUse` hooks over a local `0600` owner-only Unix domain socket (`~/.cache/agentnotch/approval.sock`).
- Pops an actionable approval banner directly below the notch with command/path preview and 4 one-click actions:
  - **Allow** (`İzin Ver`) — approve this invocation
  - **Session** (`Oturum`) — auto-approve this tool for the current session
  - **Terminal** (`ask`) — hand the prompt back to your terminal
  - **Deny** (`Reddet`) — block execution with a clear reason
- **Configurable Tool Categories:** Shell commands (`run_command` / `Bash`) enabled by default; optionally watch file edits (`write_file`, `edit_file`, `Write`, `Edit`, `MultiEdit`, `delete_file`) and subagent/browser calls. Toggle approval on/off in one click from the HUD header shield button.
- **Strict Fail-Open Safety:** If AgentNotch is closed, disabled, or unanswered for 90 seconds, the bridge fails open (`{}` / `passthrough`) so no terminal ever hangs.

### Multi-Session Tracker
- Tracks multiple simultaneous terminal sessions (e.g. parallel `agy` or `claude` terminals) via an `fcntl.flock`-synchronized registry (`~/.cache/agentnotch/sessions.json`).
- Displays each session's project folder, agent/model badge, live active tool, ticking stopwatch, and last-turn token/duration stats — with quick click-to-focus terminal and Finder reveal.
- Shows an active session count badge beside the 3-dot animation in the left notch ear when multiple terminals run concurrently.

### Productivity Extras
- **Smart Anti-Spam Alerts & Sounds:** Threshold crossing alerts (warning/critical), quota reset notifications, turn completion chimes with volume & minimum duration filters, and notification click-to-focus terminal.
- **Local Dev Servers Tab:** Scans listening local development ports (`DevServerScanner`) with one-click browser open and process termination.
- **Global Hotkey & Launch at Login:** Toggle the HUD from any app (`⌥⇧A`, `⌥⇧N`, or `⌃⌥A`) via Carbon hotkeys and launch automatically with `SMAppService`.

---

## Requirements

- **macOS 26.0 (Tahoe)** or later
- **Swift 6.2+** Command Line Tools (or Xcode)
- **Python 3** (used by the standalone `~/.local/share/agentnotch/bridge.py` CLI hook bridge)

---

## Installation

### Build & Run from Source

```bash
git clone https://github.com/mehmetfatihinal/AgentNotch.git
cd AgentNotch

# 1. Run the 21-test verification suite (no Xcode required)
swift run AgentNotchSelfTests

# 2. Build and ad-hoc sign the .app bundle (also generates AppIcon.icns)
./scripts/build-app.sh

# 3. Install non-destructive CLI hooks for Antigravity & Claude Code
./build/AgentNotch.app/Contents/MacOS/AgentNotch --install-bridges

# 4. Copy to /Applications and launch
rm -rf /Applications/AgentNotch.app
ditto build/AgentNotch.app /Applications/AgentNotch.app
open /Applications/AgentNotch.app
```

### CLI Utilities

```bash
# Install / update ~/.local/share/agentnotch/bridge.py and CLI hook entries (preserves existing hooks)
/Applications/AgentNotch.app/Contents/MacOS/AgentNotch --install-bridges

# Run a single sanitized quota probe across all providers (prints JSON, zero secrets)
/Applications/AgentNotch.app/Contents/MacOS/AgentNotch --probe-only
```

---

## Architecture

```mermaid
flowchart LR
    CLI["CLI Agents (agy / claude / codex)"] -->|"Hooks & statusLine"| Bridge["~/.local/share/agentnotch/bridge.py"]
    Bridge -->|"Atomic JSON + flock"| Cache["~/.cache/agentnotch/ (sessions, activity, status)"]
    Bridge <-->|"PreToolUse Unix Socket (0600)"| Server["ApprovalServer"]
    Cache --> Coord["UsageCoordinator (MainActor)"]
    Server <--> Coord
    CLI -->|"agy usage --json / OAuth"| Providers["AgentNotchCore Providers"]
    Providers --> Coord
    Coord --> HUD["NotchRootView & NotchWindowController (Liquid Glass)"]
```

### Project Layout

```text
AgentNotch/
├── Package.swift
├── scripts/
│   ├── build-app.sh                 # Release build, Info.plist, iconutil & codesign
│   └── generate-icon.swift          # Programmatic 1024x1024 Liquid Glass AppIcon renderer
├── Sources/
│   ├── AgentNotchCore/
│   │   ├── Models/                  # AgentUsage, AppPreferences, sessions & approval models
│   │   ├── Providers/               # GeminiProvider, ClaudeProvider, CodexProvider, UsageCoordinator
│   │   ├── Storage/                 # HookBridgeManager, ApprovalServer, KeychainStore, QuotaHistoryStore
│   │   └── Utilities/               # NotchGeometry, AlertEvaluator, DevServerScanner, TurkishFormatters
│   ├── AgentNotch/
│   │   ├── AgentNotchMain.swift     # Entry point, CLI flags & AppDelegate lifecycle
│   │   ├── Views/                   # NotchRootView, ApprovalBannerView, QuestionBannerView, SessionsSectionView, SettingsView, etc.
│   │   ├── Window/                  # NotchPanel, NotchWindowController, MenuBarController
│   │   ├── System/                  # GlobalHotkeyManager, NotificationManager, LaunchAtLoginManager
│   │   └── Theme/                   # AgentTheme & NotchShellShape
│   └── AgentNotchSelfTests/         # Standalone 20-test executable runner (CLT-compatible)
└── Tests/
    └── AgentNotchTests/             # XCTest suite (Xcode-compatible)
```

---

## Security & Privacy

- **100% Local-First:** Zero analytics, zero telemetry, zero third-party backend servers.
- **No Unwanted Keychain Prompts:** External Claude Keychain OAuth reads are strictly opt-in (`Ayarlar → Ajanlar`). Optional API keys are stored exclusively in your macOS Keychain.
- **Non-Destructive Hook Setup:** Installing bridges automatically creates `.agentnotch.bak` backups and merges into `~/.claude/settings.json` and `~/.gemini/config/hooks.json` (under its own `app.agentnotch` group) without overwriting existing user hooks or custom status lines.
- **Hardened Approval Socket:** `~/.cache/agentnotch/approval.sock` is created with strict `0600` owner-only permissions and fails open if the app exits, crashes, or times out.

---

## Türkçe Özet

**AgentNotch**, macOS 26 (Tahoe) **Liquid Glass** tasarım diline özel olarak SwiftUI ve AppKit ile geliştirilmiş, MacBook çentiği (notch) ve menü çubuğunda çalışan ücretsiz ve açık kaynaklı yapay zeka ajan monitörüdür.

### Öne Çıkan Özellikler
- **Liquid Glass Çentik Arayüzü:** Kapalıyken MacBook çentiğiyle birebir siyah bütünleşen kulaklar; üzerine gelindiğinde veya `⌥⇧A` kısayoluyla 120fps yay animasyonuyla saydam Liquid Glass panele açılır.
- **Çoklu Ajan Kota Takibi:** **Antigravity / Gemini** (canlı `agy usage --json` 5 saatlik & haftalık kotalar), **Claude Code** (resmi `statusLine` + hook köprüsü) ve **OpenAI Codex** kotalarını anlık izler.
- **Canlı Düşünme, Soru Uyarısı & Token Dili (Peek):** Ajan düşünürken sol kulakta 3 nokta animasyonu, soru sorduğunda (`ask_question` / `AskUserQuestion` veya metin içi soru) çalışma animasyonunu bırakıp mor `?` simgesi + çentik altında **"Antigravity soru soruyor"** kartı + **Yanıtla** kısayolu + sesli bildirim gösterir; cevap bittiğinde yeşil tik ve `🔥 token · ⏱ süre` dili açılır.
- **Notch İzin Onayı (`PreToolUse`):** Ajanın çalıştırmak istediği terminal komutlarını (ve isteğe bağlı dosya düzenleme / tarayıcı araçlarını) terminale geçmeden doğrudan çentikten **İzin Ver**, **Oturum**, **Terminal** veya **Reddet** düğmeleriyle yönetir. Uygulama kapalıysa veya 90 sn içinde yanıt verilmezse *fail-open* çalışır, terminal asla takılmaz.
- **Çoklu Oturum Takibi:** Aynı anda birden fazla terminalde çalışan ajan oturumlarını proje adı, aktif araç, canlı kronometre ve son tur token bilgisiyle listeler; birden fazla oturum aktifken sol kulakta sayı rozeti gösterir.
- **Ayarlar Stüdyosu & Ek Modüller:** Cam koyuluğu, köşe yuvarlaklıkları, kenar parıltısı, hover gecikmeleri, bildirim eşikleri ve sesleri canlı özelleştirilebilir; ayrıca kota tüketim hızı grafiği (Sparkline) ve yerel Dev Sunucuları sekmesi içerir.

### Hızlı Kurulum
```bash
git clone https://github.com/mehmetfatihinal/AgentNotch.git
cd AgentNotch
swift run AgentNotchSelfTests
./scripts/build-app.sh
./build/AgentNotch.app/Contents/MacOS/AgentNotch --install-bridges
rm -rf /Applications/AgentNotch.app && ditto build/AgentNotch.app /Applications/AgentNotch.app
open /Applications/AgentNotch.app
```

---

## License

Released under the [MIT License](LICENSE).
