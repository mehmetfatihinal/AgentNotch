import AgentNotchCore
import CoreGraphics
import Darwin
import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func assertTrue(_ condition: Bool, _ message: String, file: String = #fileID, line: Int = #line) throws {
    if !condition {
        throw TestFailure(description: "[\(file):\(line)] \(message)")
    }
}

func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: String = #fileID, line: Int = #line) throws {
    if actual != expected {
        throw TestFailure(description: "[\(file):\(line)] \(message) expected=\(expected) actual=\(actual)")
    }
}

func runAllTests() throws {
    // 1. Claude OAuth parsing
    do {
        let json = """
        {
          "five_hour": {
            "utilization": 34.5,
            "resets_at": "2026-12-16T22:30:00.000Z"
          },
          "seven_day": {
            "utilization": 62.0,
            "resets_at": "2026-12-20T12:00:00Z"
          },
          "extra_usage": {
            "is_enabled": true,
            "used_credits": 450,
            "monthly_limit": 2000
          }
        }
        """.data(using: .utf8)!

        let result = ClaudeProvider.parseOAuthUsageJSON(data: json, planHint: "Max")
        try assertEqual(result.planName, "Max", "Claude plan")
        try assertEqual(result.quotas.count, 2, "Claude quota count")
        try assertEqual(result.quotas[0].label, "5 Saatlik")
        try assertEqual(result.quotas[0].usedPercent, 34.5)
        try assertEqual(result.quotas[0].remainingPercent, 65.5)
        try assertEqual(result.quotas[1].label, "7 Günlük")
        try assertEqual(result.quotas[1].remainingPercent, 38.0)
        try assertEqual(result.creditsLabel, "Ek: $4.50 / $20")
        print("PASS: Claude OAuth usage JSON parsing")
    }

    // 2. Claude local JSONL accumulation
    do {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let now = Date(timeIntervalSince1970: 1_797_440_000)
        let iso = ISO8601DateFormatter()
        let recentTS = iso.string(from: now.addingTimeInterval(-1800))
        let oldTS = iso.string(from: now.addingTimeInterval(-10 * 3600))

        let jsonl = """
        {"timestamp":"\(recentTS)","message":{"model":"claude-opus-5-5","usage":{"input_tokens":1200,"output_tokens":300,"cache_read_input_tokens":5000,"cache_creation_input_tokens":500}}}
        {"timestamp":"\(oldTS)","message":{"model":"claude-sonnet-5","usage":{"input_tokens":400,"output_tokens":100,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}
        """
        let fileURL = tmpDir.appendingPathComponent("session.jsonl")
        try jsonl.write(to: fileURL, atomically: true, encoding: .utf8)

        var in5 = 0, out5 = 0, cache5 = 0, total24 = 0, total7d = 0
        var model: String?
        var latestDate = Date.distantPast

        ClaudeProvider.accumulateJSONLFile(
            at: fileURL,
            cutoff5h: now.addingTimeInterval(-5 * 3600),
            cutoff24h: now.addingTimeInterval(-24 * 3600),
            cutoff7d: now.addingTimeInterval(-7 * 24 * 3600),
            input5h: &in5,
            output5h: &out5,
            cached5h: &cache5,
            total24h: &total24,
            total7d: &total7d,
            latestModel: &model,
            latestDate: &latestDate
        )

        try assertEqual(in5, 1200)
        try assertEqual(out5, 300)
        try assertEqual(cache5, 5500)
        try assertEqual(total24, 7500)
        try assertEqual(total7d, 7500)
        try assertEqual(model, "claude-opus-5-5")
        print("PASS: Claude local JSONL accumulation")

        let accountJSON = """
        {"oauthAccount":{"emailAddress":"dev@example.com","organizationType":"claude_pro"}}
        """.data(using: .utf8)!
        let acct = ClaudeProvider.parseLocalAccountInfo(data: accountJSON)
        try assertEqual(acct?.email, "dev@example.com")
        try assertEqual(acct?.planName, "Pro")
        print("PASS: Claude local account info parsing")
    }

    // 3. Codex wham/usage parsing
    do {
        let now = Date(timeIntervalSince1970: 1_797_440_000)
        let futureReset = Int(now.addingTimeInterval(3600).timeIntervalSince1970)
        let json = """
        {
          "plan_type": "plus",
          "rate_limit": {
            "primary_window": {
              "used_percent": 22.0,
              "limit_window_seconds": 18000,
              "reset_at": \(futureReset)
            },
            "secondary_window": {
              "used_percent": 15.0,
              "limit_window_seconds": 604800,
              "reset_at": \(futureReset + 86400)
            }
          },
          "credits": {
            "has_credits": false,
            "unlimited": false
          }
        }
        """.data(using: .utf8)!

        let snapshot = CodexProvider.parseWhamUsageJSON(data: json, now: now)
        try assertEqual(snapshot.planName, "Plus")
        try assertEqual(snapshot.quotas.count, 2)
        try assertEqual(snapshot.quotas[0].label, "5 Saatlik")
        try assertEqual(snapshot.quotas[0].remainingPercent, 78.0)
        try assertEqual(snapshot.quotas[1].label, "7 Günlük")
        try assertEqual(snapshot.quotas[1].remainingPercent, 85.0)

        let maxedJSON = """
        {"plan_type":"free","rate_limit":{"primary_window":{"used_percent":100.0,"limit_window_seconds":2592000,"reset_at":\(futureReset)}}}
        """.data(using: .utf8)!
        let maxedSnapshot = CodexProvider.parseWhamUsageJSON(data: maxedJSON, now: now)
        try assertEqual(maxedSnapshot.quotas.first?.remainingPercent, 0.0)
        try assertEqual(maxedSnapshot.note, "Dönemlik limit doldu (canlı OAuth)")
        print("PASS: Codex wham/usage JSON parsing")
    }

    // 4. Codex expired rollout reset
    do {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pastReset = Int(now.addingTimeInterval(-300).timeIntervalSince1970)
        let rollout = """
        {"type":"turn_context","payload":{"model":"gpt-5.3-codex"}}
        {"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":500,"total_tokens":10500}},"rate_limits":{"plan_type":"free","primary":{"used_percent":98.0,"window_minutes":43200,"resets_at":\(pastReset)}}}}
        """.data(using: .utf8)!

        let snapshot = CodexProvider.parseRolloutJSONL(data: rollout, now: now)
        try assertTrue(snapshot != nil, "Snapshot should parse")
        try assertEqual(snapshot?.planName, "Free")
        try assertEqual(snapshot?.tokens?.activeModel, "gpt-5.3-codex")
        try assertEqual(snapshot?.tokens?.totalTokens, 10500)
        try assertEqual(snapshot?.quotas.first?.label, "30 Günlük")
        try assertEqual(snapshot?.quotas.first?.usedPercent, 0)
        try assertEqual(snapshot?.quotas.first?.remainingPercent, 100)
        try assertEqual(snapshot?.note?.contains("sıfırlandı"), true)
        print("PASS: Codex expired rollout reset")
    }

    // 5. Gemini buckets parsing
    do {
        let data = """
        {
          "buckets": [
            {
              "modelId": "gemini-2.5-pro",
              "remainingFraction": 0.72,
              "resetTime": "2026-12-17T08:00:00Z"
            },
            {
              "modelId": "gemini-2.5-pro-preview",
              "remainingFraction": 0.85,
              "resetTime": "2026-12-17T08:00:00Z"
            },
            {
              "modelId": "gemini-2.5-flash",
              "remainingFraction": 0.94,
              "resetTime": "2026-12-17T08:00:00Z"
            }
          ]
        }
        """.data(using: .utf8)!

        let quotas = GeminiProvider.parseQuotaBuckets(data: data)
        try assertEqual(quotas.count, 2)
        try assertEqual(quotas[0].label, "Gemini Pro")
        try assertEqual(Int(quotas[0].remainingPercent.rounded()), 72)
        try assertEqual(quotas[1].label, "Gemini Flash")
        try assertEqual(Int(quotas[1].remainingPercent.rounded()), 94)
        print("PASS: Gemini quota buckets parsing")
    }

    // 6. NotchGeometry physical & external
    do {
        let notchedInput = ScreenGeometryInput(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            safeAreaTop: 37,
            auxTopLeft: CGRect(x: 0, y: 945, width: 656, height: 37),
            auxTopRight: CGRect(x: 856, y: 945, width: 656, height: 37)
        )
        let notched = NotchGeometry.compute(from: notchedInput)
        try assertTrue(notched.hasPhysicalNotch, "Physical notch flag")
        try assertEqual(notched.notchWidth, 200)
        try assertEqual(notched.notchHeight, 37)
        try assertEqual(notched.collapsedFrame.maxY, 982)
        try assertEqual(notched.collapsedFrame.width, 316)

        let expanded = notched.expandedFrame(height: 410)
        try assertEqual(expanded.width, 432)
        try assertEqual(expanded.height, 410)
        try assertEqual(expanded.maxY, 982)
        try assertTrue(abs(expanded.midX - 756) <= 1, "Centered horizontally")

        let externalInput = ScreenGeometryInput(
            frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            safeAreaTop: 0
        )
        let external = NotchGeometry.compute(from: externalInput)
        try assertTrue(!external.hasPhysicalNotch, "Non-notch display")
        try assertEqual(external.notchWidth, NotchGeometry.syntheticNotchWidth)
        try assertEqual(external.collapsedFrame.maxY, 1080)
        try assertEqual(external.expandedFrame(height: 410).maxY, 1080)
        print("PASS: NotchGeometry calculation")
    }

    // 7. TurkishFormatters
    do {
        let now = Date(timeIntervalSince1970: 1_797_440_000)
        try assertEqual(TurkishFormatters.formatResetCountdown(to: now.addingTimeInterval(-5), now: now), "Yenileniyor")
        try assertEqual(TurkishFormatters.formatResetCountdown(to: now.addingTimeInterval(25 * 60), now: now), "25 dk sonra")
        try assertEqual(TurkishFormatters.formatResetCountdown(to: now.addingTimeInterval(2 * 3600 + 14 * 60), now: now), "2 sa 14 dk sonra")
        try assertEqual(TurkishFormatters.formatResetCountdown(to: now.addingTimeInterval(26 * 3600), now: now), "1 gün 2 sa sonra")

        try assertEqual(TurkishFormatters.formatTokenCount(850), "850")
        try assertEqual(TurkishFormatters.formatTokenCount(45_300), "45.3K")
        try assertEqual(TurkishFormatters.formatTokenCount(1_250_000), "1.2M")
        try assertEqual(TurkishFormatters.formatPercent(64.4), "%64")
        print("PASS: TurkishFormatters")
    }

    // 8. Antigravity `agy usage --json` parsing
    do {
        let now = Date(timeIntervalSince1970: 1_797_440_000)
        let agyJSON = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.74, "reset_time": "2026-12-21T08:23:19Z"},
                    {"id": "gemini-5h", "window": "5h", "remaining_fraction": 0.84, "reset_time": "2026-12-16T21:58:23Z"}
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {"id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.50, "reset_time": "2026-12-18T16:49:53Z"},
                    {"id": "3p-5h", "window": "5h", "remaining_fraction": 1.0}
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let parsed = GeminiProvider.parseAgyUsageJSON(data: agyJSON, now: now)
        try assertTrue(parsed != nil, "Should parse agy usage JSON")
        try assertEqual(parsed?.quotas.count, 4)
        try assertEqual(parsed?.quotas[0].label, "Gemini (5 Saatlik)")
        try assertEqual(Int((parsed?.quotas[0].remainingPercent ?? 0).rounded()), 84)
        try assertEqual(parsed?.quotas[1].label, "Gemini (Haftalık)")
        try assertEqual(Int((parsed?.quotas[1].remainingPercent ?? 0).rounded()), 74)
        try assertEqual(parsed?.quotas[2].label, "Claude/GPT (5 Saatlik)")
        try assertEqual(Int((parsed?.quotas[2].remainingPercent ?? 0).rounded()), 100)
        try assertEqual(parsed?.quotas[3].label, "Claude/GPT (Haftalık)")
        try assertEqual(Int((parsed?.quotas[3].remainingPercent ?? 0).rounded()), 50)

        let agyState = ProviderState(kind: .gemini, status: .connected, source: .cli, quotas: parsed?.quotas ?? [])
        try assertEqual(agyState.primaryQuotaWindow?.id, "agy-gemini-5h")
        try assertEqual(Int((agyState.primaryRemainingPercent ?? 0).rounded()), 84)
        print("PASS: Antigravity agy usage JSON parsing")
    }

    // 9. Claude Code statusLine JSON parsing
    do {
        let now = Date(timeIntervalSince1970: 1_797_440_000)
        let futureReset = Int(now.addingTimeInterval(7200).timeIntervalSince1970)
        let statusLineJSON = """
        {
          "model": {"display_name": "Claude Opus 5.5"},
          "context_window": {"used_percentage": 22.5},
          "cost": {"total_cost_usd": 0.42},
          "rate_limits": {
            "five_hour": {"used_percentage": 34.0, "resets_at": \(futureReset)},
            "seven_day": {"used_percentage": 12.0, "resets_at": \(futureReset + 86400)},
            "spend_limit": {"used_usd": 7.5, "limit_usd": 50.0}
          },
          "_capturedAt": \(Int(now.timeIntervalSince1970))
        }
        """.data(using: .utf8)!

        let sl = ClaudeProvider.parseStatusLineJSON(data: statusLineJSON, now: now)
        try assertTrue(sl != nil, "Should parse statusLine JSON")
        try assertEqual(sl?.modelDisplayName, "Claude Opus 5.5")
        try assertEqual(sl?.contextUsedPercent, 22.5)
        try assertEqual(sl?.costUSD, 0.42)
        try assertEqual(sl?.quotas.count, 2)
        try assertEqual(sl?.quotas[0].label, "5 Saatlik")
        try assertEqual(sl?.quotas[0].remainingPercent, 66.0)
        try assertEqual(sl?.creditsLabel, "Limit: $7.50 / $50")
        print("PASS: Claude Code statusLine JSON parsing")
    }

    // 10. HookBridgeManager non-destructive merge & uninstall
    do {
        let tmpHome = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: tmpHome.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmpHome.appendingPathComponent(".gemini/config"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpHome) }

        let existingClaude = """
        {
          "model": "opus",
          "hooks": {
            "PreToolUse": [
              {"matcher": "Grep|Glob", "hooks": [{"type": "command", "command": "~/.claude/hooks/cbm-code-discovery-gate"}]}
            ]
          }
        }
        """
        try existingClaude.write(to: tmpHome.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)

        let existingAgy = """
        {
          "app.existing": {"enabled": true, "Stop": [{"type": "command", "command": "/bin/true"}]}
        }
        """
        try existingAgy.write(to: tmpHome.appendingPathComponent(".gemini/config/hooks.json"), atomically: true, encoding: .utf8)

        let mgr = HookBridgeManager(homeDirectory: tmpHome)
        try mgr.installClaudeBridge()
        try mgr.installAntigravityHooks()
        try assertTrue(mgr.isClaudeBridgeInstalled(), "Claude bridge should be installed")
        try assertTrue(mgr.isAntigravityBridgeInstalled(), "Antigravity bridge should be installed")

        let mergedClaude = try String(contentsOf: mgr.claudeSettingsURL, encoding: .utf8)
        try assertTrue(mergedClaude.contains("cbm-code-discovery-gate"), "Existing Claude hook must be preserved")
        try assertTrue(mergedClaude.contains("bridge.py"), "AgentNotch Claude bridge must be added")

        let mergedAgy = try String(contentsOf: mgr.antigravityHooksURL, encoding: .utf8)
        try assertTrue(mergedAgy.contains("app.existing"), "Existing Antigravity hook group must be preserved")
        try assertTrue(mergedAgy.contains("app.agentnotch"), "AgentNotch Antigravity hook group must be added")

        try mgr.uninstallClaudeBridge()
        try mgr.uninstallAntigravityHooks()
        try assertTrue(!mgr.isClaudeBridgeInstalled(), "Claude bridge should be uninstalled")
        try assertTrue(!mgr.isAntigravityBridgeInstalled(), "Antigravity bridge should be uninstalled")

        let afterClaude = try String(contentsOf: mgr.claudeSettingsURL, encoding: .utf8)
        try assertTrue(afterClaude.contains("cbm-code-discovery-gate"), "Existing Claude hook preserved after uninstall")
        let afterAgy = try String(contentsOf: mgr.antigravityHooksURL, encoding: .utf8)
        try assertTrue(afterAgy.contains("app.existing"), "Existing Antigravity hook preserved after uninstall")
        print("PASS: HookBridgeManager non-destructive merge & uninstall")
    }

    // 11. AppPreferences backward-compatible decoding & agent visibility
    do {
        let legacyJSON = #"{"hoverToExpand":true,"refreshIntervalSeconds":60,"showMenuBarIcon":true,"claudeKeychainEnabled":false}"#.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(AppPreferences.self, from: legacyJSON)
        try assertEqual(decodedLegacy.refreshIntervalSeconds, 60)
        try assertEqual(decodedLegacy.enabledAgents, Set(AgentKind.allCases))

        var custom = decodedLegacy
        custom.enabledAgents = [.gemini]
        let encoded = try JSONEncoder().encode(custom)
        let roundTripped = try JSONDecoder().decode(AppPreferences.self, from: encoded)
        try assertEqual(roundTripped.enabledAgents, [.gemini])
        try assertTrue(roundTripped.isEnabled(.gemini), "Gemini enabled")
        try assertTrue(!roundTripped.isEnabled(.codex), "Codex disabled")
        try assertTrue(!roundTripped.isEnabled(.claude), "Claude disabled")
        print("PASS: AppPreferences backward-compatible enabledAgents decoding")
    }

    // 12. HookBridgeManager activity phase transitions (thinking -> tool -> completed -> idle)
    do {
        let now = Date(timeIntervalSince1970: 1_797_450_000)
        let ts = Int(now.timeIntervalSince1970)

        let thinkingData = #"{"event":"PreInvocation","phase":"thinking","running":true,"timestamp":\#(ts)}"#.data(using: .utf8)!
        let thinking = HookBridgeManager.parseActivityJSON(data: thinkingData, now: now.addingTimeInterval(5))
        try assertEqual(thinking?.phase, .thinking)
        try assertEqual(thinking?.isRunning, true)
        try assertEqual(thinking?.label, "Düşünüyor...")

        let toolData = #"{"event":"PreToolUse","phase":"usingTool","tool":"run_command","running":true,"timestamp":\#(ts)}"#.data(using: .utf8)!
        let toolAct = HookBridgeManager.parseActivityJSON(data: toolData, now: now.addingTimeInterval(5))
        try assertEqual(toolAct?.phase, .usingTool)
        try assertEqual(toolAct?.toolName, "run_command")
        try assertEqual(toolAct?.label, "Çalışıyor · run_command")

        let stopData = #"{"event":"Stop","phase":"completed","running":false,"timestamp":\#(ts)}"#.data(using: .utf8)!
        let completed = HookBridgeManager.parseActivityJSON(data: stopData, now: now.addingTimeInterval(5))
        try assertEqual(completed?.phase, .completed)
        try assertEqual(completed?.isRunning, false)
        try assertEqual(completed?.label, "Tamamlandı")

        let settled = HookBridgeManager.parseActivityJSON(data: stopData, now: now.addingTimeInterval(45))
        try assertEqual(settled?.phase, .idle)
        try assertEqual(settled?.isRunning, false)
        print("PASS: HookBridgeManager activity phase transitions")
    }

    // 13. RightEarMode selection, compact countdown & backward-compatible hotkey/rightEar preferences
    do {
        let now = Date(timeIntervalSince1970: 1_797_450_000)
        let q5h = QuotaWindow(id: "agy-gemini-5h", label: "Gemini (5 Saatlik)", usedPercent: 19, resetsAt: now.addingTimeInterval(3 * 3600 + 42 * 60), windowMinutes: 300)
        let qWeekly = QuotaWindow(id: "agy-gemini-weekly", label: "Gemini (Haftalık)", usedPercent: 26, resetsAt: now.addingTimeInterval(4 * 86400 + 14 * 3600), windowMinutes: 10080)
        let q3p = QuotaWindow(id: "agy-3p-weekly", label: "Claude/GPT (Haftalık)", usedPercent: 50, resetsAt: now.addingTimeInterval(86400), windowMinutes: 10080)
        let state = ProviderState(kind: .gemini, status: .connected, source: .cli, quotas: [q5h, qWeekly, q3p])

        try assertEqual(state.quotaWindow(for: .fiveHour)?.id, "agy-gemini-5h")
        try assertEqual(state.quotaWindow(for: .weekly)?.id, "agy-gemini-weekly")
        try assertEqual(state.quotaWindow(for: .resetCountdown)?.id, "agy-gemini-5h")

        try assertEqual(TurkishFormatters.formatCompactCountdown(to: now.addingTimeInterval(25 * 60), now: now), "25d")
        try assertEqual(TurkishFormatters.formatCompactCountdown(to: now.addingTimeInterval(3 * 3600 + 42 * 60), now: now), "3s42d")
        try assertEqual(TurkishFormatters.formatCompactCountdown(to: now.addingTimeInterval(4 * 86400 + 14 * 3600), now: now), "4g14s")

        let legacy = #"{"hoverToExpand":true,"refreshIntervalSeconds":60,"showMenuBarIcon":true,"claudeKeychainEnabled":false,"enabledAgents":["gemini"]}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: legacy)
        try assertEqual(decoded.rightEarMode, .fiveHour)
        try assertEqual(decoded.hotkeyPreset, .optionShiftA)
        print("PASS: RightEarMode, compact countdown & preferences compatibility")
    }

    // 14. AlertEvaluator quota threshold, reset recovery & anti-spam completion alerts
    do {
        let startup = Date(timeIntervalSince1970: 1_797_450_000)
        var evaluator = AlertEvaluator(startupDate: startup)

        func makeState(remaining: Double) -> ProviderState {
            ProviderState(
                kind: .gemini,
                status: .connected,
                source: .cli,
                quotas: [QuotaWindow(id: "agy-gemini-5h", label: "Gemini (5 Saatlik)", usedPercent: 100 - remaining, windowMinutes: 300)]
            )
        }

        // First observation establishes baseline silently
        try assertEqual(evaluator.evaluateQuota(for: makeState(remaining: 45), enabled: true).count, 0)
        // Cross below 20% -> warning20 once
        let low20 = evaluator.evaluateQuota(for: makeState(remaining: 18), enabled: true)
        try assertEqual(low20.count, 1)
        try assertEqual(low20.first?.kind, .quotaLow20(remainingPercent: 18))
        // Staying at 15% does not re-fire
        try assertEqual(evaluator.evaluateQuota(for: makeState(remaining: 15), enabled: true).count, 0)
        // Cross below 10% -> critical10
        let crit10 = evaluator.evaluateQuota(for: makeState(remaining: 9), enabled: true)
        try assertEqual(crit10.count, 1)
        try assertEqual(crit10.first?.kind, .quotaCritical10(remainingPercent: 9))
        // Window resets to 100% -> quotaRefreshed
        let reset = evaluator.evaluateQuota(for: makeState(remaining: 100), enabled: true)
        try assertEqual(reset.count, 1)
        try assertEqual(reset.first?.kind, .quotaRefreshed(remainingPercent: 100))

        // Historical Stop before startup -> ignored
        let staleStop = LiveActivity(phase: .completed, isRunning: false, label: "Cevapladı", updatedAt: startup.addingTimeInterval(-10))
        try assertTrue(evaluator.evaluateActivity(for: .gemini, activity: staleStop, enabled: true) == nil, "Stale stop ignored")

        // Live thinking -> fresh completed -> fires once, deduplicates same timestamp
        let thinking = LiveActivity(phase: .thinking, isRunning: true, label: "Düşünüyor...", updatedAt: startup.addingTimeInterval(5))
        try assertTrue(evaluator.evaluateActivity(for: .gemini, activity: thinking, enabled: true) == nil, "Thinking does not alert")

        let freshStop = LiveActivity(phase: .completed, isRunning: false, label: "Cevapladı · 3.1K token · 12s", lastTurnTokens: 3100, lastTurnDurationSeconds: 12, updatedAt: startup.addingTimeInterval(15))
        let doneEvent = evaluator.evaluateActivity(for: .gemini, activity: freshStop, enabled: true)
        try assertEqual(doneEvent?.kind, .turnCompleted(tokens: 3100, durationSeconds: 12))
        try assertTrue(doneEvent?.body.contains("3.1K token") == true, "Notification body should include token count")
        try assertTrue(evaluator.evaluateActivity(for: .gemini, activity: freshStop, enabled: true) == nil, "Duplicate stop deduplicated")
        print("PASS: AlertEvaluator quota & turn-completion anti-spam state machine")
    }

    // 15. HookBridgeManager Stop payload with per-turn tokens & duration
    do {
        let now = Date(timeIntervalSince1970: 1_797_450_000)
        let ts = Int(now.timeIntervalSince1970)
        let stopJSON = #"{"event":"Stop","phase":"completed","running":false,"timestamp":\#(ts),"turnTokens":4250,"turnInputTokens":3100,"turnOutputTokens":1150,"turnDurationSeconds":14}"#.data(using: .utf8)!
        let parsed = HookBridgeManager.parseActivityJSON(data: stopJSON, now: now.addingTimeInterval(2))
        try assertEqual(parsed?.phase, .completed)
        try assertEqual(parsed?.lastTurnTokens, 4250)
        try assertEqual(parsed?.lastTurnInputTokens, 3100)
        try assertEqual(parsed?.lastTurnOutputTokens, 1150)
        try assertEqual(parsed?.lastTurnDurationSeconds, 14)
        try assertEqual(parsed?.label, "4.2K · 14s")
        print("PASS: HookBridgeManager per-turn token & duration parsing")
    }

    // 16. QuotaHistoryStore burn-rate & reset-jump handling
    do {
        let now = Date(timeIntervalSince1970: 1_797_450_000)
        let samples = [
            QuotaSample(timestamp: now.addingTimeInterval(-7200), remainingPercent: 20),
            QuotaSample(timestamp: now.addingTimeInterval(-3600), remainingPercent: 100), // reset jump!
            QuotaSample(timestamp: now.addingTimeInterval(-1800), remainingPercent: 90),
            QuotaSample(timestamp: now, remainingPercent: 80)
        ]
        let estimate = QuotaHistoryStore.computeBurnRate(samples: samples, now: now)
        try assertTrue(abs(estimate.percentPerHour - 20.0) < 0.5, "Burn rate should be ~20%/h")
        try assertTrue(abs((estimate.estimatedHoursToEmpty ?? 0) - 4.0) < 0.1, "ETA should be ~4h")
        try assertEqual(estimate.formattedETA, "~4 sa")
        print("PASS: QuotaHistoryStore burn-rate & reset segmentation")
    }

    // 17. DevServerScanner lsof parsing
    do {
        let lsof = """
        COMMAND   PID USER   FD   TYPE DEVICE SIZE/OFF NODE NAME
        node    12345 user   22u  IPv6 0x1234      0t0  TCP *:3000 (LISTEN)
        node    12345 user   23u  IPv4 0x1235      0t0  TCP 127.0.0.1:3000 (LISTEN)
        python3 22222 user    5u  IPv4 0x2234      0t0  TCP 127.0.0.1:8080 (LISTEN)
        ssh       999 user    4u  IPv4 0x9999      0t0  TCP *:22 (LISTEN)
        """
        let servers = DevServerScanner.parseLsofOutput(lsof)
        try assertEqual(servers.count, 2)
        try assertEqual(servers[0].port, 3000)
        try assertEqual(servers[0].processName, "node")
        try assertEqual(servers[1].port, 8080)
        try assertEqual(servers[1].processName, "python3")
        print("PASS: DevServerScanner lsof parsing")
    }

    // 18. Full Settings Studio AppPreferences round-trip & custom alert thresholds
    do {
        var custom = AppPreferences()
        custom.glassDarkness = 0.72
        custom.topShoulderRadius = 22
        custom.bottomCornerRadius = 32
        custom.rimGlowOpacity = 0.30
        custom.hudWidthPreset = .wide
        custom.thinkingDotTheme = .purple
        custom.thinkingDotSpeed = 1.4
        custom.animationStyle = .fluid
        custom.quotaWarningThreshold = 30
        custom.quotaCriticalThreshold = 15
        custom.minTurnDurationForAlertSeconds = 6
        custom.soundVolume = 0.5
        custom.rightEarMode = .hidden

        let rt = try JSONDecoder().decode(AppPreferences.self, from: try JSONEncoder().encode(custom))
        try assertEqual(rt, custom)

        // Verify custom thresholds in AlertEvaluator
        var eval = AlertEvaluator(startupDate: Date(timeIntervalSince1970: 1_797_450_000))
        let s40 = ProviderState(kind: .gemini, status: .connected, source: .cli, quotas: [QuotaWindow(id: "agy-gemini-5h", label: "5s", usedPercent: 60, windowMinutes: 300)])
        let s28 = ProviderState(kind: .gemini, status: .connected, source: .cli, quotas: [QuotaWindow(id: "agy-gemini-5h", label: "5s", usedPercent: 72, windowMinutes: 300)])
        try assertEqual(eval.evaluateQuota(for: s40, enabled: true, warningThreshold: 30, criticalThreshold: 15).count, 0)
        let warn = eval.evaluateQuota(for: s28, enabled: true, warningThreshold: 30, criticalThreshold: 15)
        try assertEqual(warn.count, 1)
        try assertEqual(warn.first?.kind, .quotaLow20(remainingPercent: 28))
        print("PASS: Settings Studio preferences & custom alert thresholds")
    }

    // 19. Multi-session registry parsing, priority ordering & waitingApproval activity
    do {
        let now = Date(timeIntervalSince1970: 1_797_460_000)
        let ts = Int(now.timeIntervalSince1970)
        let sessionsJSON = """
        {
          "antigravity:sess-1": {
            "id": "antigravity:sess-1",
            "agent": "antigravity",
            "sessionId": "sess-1",
            "projectName": "AgentNotch",
            "cwd": "/Users/demo/Projects/AgentNotch",
            "model": "gemini-3-pro",
            "phase": "thinking",
            "turnStartedAt": \(ts - 14),
            "updatedAt": \(ts - 2)
          },
          "antigravity:sess-2": {
            "id": "antigravity:sess-2",
            "agent": "antigravity",
            "sessionId": "sess-2",
            "projectName": "BackendAPI",
            "phase": "waitingApproval",
            "toolName": "run_command",
            "turnStartedAt": \(ts - 6),
            "updatedAt": \(ts - 1)
          },
          "claude:sess-3": {
            "id": "claude:sess-3",
            "agent": "claude",
            "sessionId": "sess-3",
            "projectName": "WebApp",
            "phase": "completed",
            "lastTurnTokens": 6400,
            "lastTurnDurationSeconds": 18,
            "updatedAt": \(ts - 5)
          },
          "antigravity:stale": {
            "id": "antigravity:stale",
            "agent": "antigravity",
            "sessionId": "stale",
            "projectName": "OldProj",
            "phase": "thinking",
            "updatedAt": \(ts - 20000)
          }
        }
        """.data(using: .utf8)!

        let parsed = HookBridgeManager.parseSessionsJSON(data: sessionsJSON, now: now, completedHoldSeconds: 30)
        try assertEqual(parsed.count, 3, "Stale session >4h should be pruned")
        try assertEqual(parsed[0].id, "antigravity:sess-2")
        try assertEqual(parsed[0].phase, .waitingApproval)
        try assertEqual(parsed[0].toolName, "run_command")
        try assertEqual(parsed[1].id, "antigravity:sess-1")
        try assertEqual(parsed[1].phase, .thinking)
        try assertEqual(parsed[1].projectName, "AgentNotch")
        try assertEqual(parsed[2].id, "claude:sess-3")
        try assertEqual(parsed[2].phase, .completed)
        try assertEqual(parsed[2].lastTurnTokens, 6400)

        let waitActJSON = #"{"event":"PreToolUse","phase":"waitingApproval","tool":"run_command","running":true,"timestamp":\#(ts)}"#.data(using: .utf8)!
        let waitAct = HookBridgeManager.parseActivityJSON(data: waitActJSON, now: now.addingTimeInterval(2))
        try assertEqual(waitAct?.phase, .waitingApproval)
        try assertEqual(waitAct?.isRunning, true)
        try assertEqual(waitAct?.label, "Onay bekliyor · run_command")
        print("PASS: Multi-session parsing & waitingApproval activity")
    }

    // 20. ApprovalServer Unix socket round-trip, session auto-allow & fail-open shutdown
    do {
        let shortID = String(UUID().uuidString.prefix(8))
        let tmpDir = URL(fileURLWithPath: "/tmp/an-test-\(shortID)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let server = ApprovalServer(cacheDirectory: tmpDir)
        let reqSem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var received: [ToolApprovalRequest] = []
        }
        let box = Box()

        server.writeApprovalConfig(preferences: AppPreferences(), active: true)
        server.start(
            onRequest: { req in
                box.lock.lock()
                box.received.append(req)
                box.lock.unlock()
                reqSem.signal()
            },
            onExpired: { _ in }
        )

        // Wait briefly for listening socket creation
        var sockReady = false
        for _ in 0..<40 {
            if FileManager.default.fileExists(atPath: server.socketURL.path) {
                sockReady = true
                break
            }
            usleep(25_000)
        }
        try assertTrue(sockReady, "approval.sock should be created")

        // Verify strict 0600 permissions
        let attrs = try FileManager.default.attributesOfItem(atPath: server.socketURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        try assertEqual(perms & 0o777, 0o600, "Socket must be 0600 owner-only")

        let socketPath = server.socketURL.path
        @Sendable func sendClientRequest(_ jsonLine: String) -> String {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { return "" }
            defer { Darwin.close(fd) }
            var tv = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let pathBytes = Array(socketPath.utf8)
            withUnsafeMutableBytes(of: &addr.sun_path) { buf in
                buf.initializeMemory(as: UInt8.self, repeating: 0)
                for (i, b) in pathBytes.enumerated() { buf[i] = b }
            }
            let rc = withUnsafePointer(to: &addr) { ptr -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                    Darwin.connect(fd, sptr, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard rc == 0 else { return "" }
            let payloadBytes = Array((jsonLine + "\n").utf8)
            _ = payloadBytes.withUnsafeBufferPointer { Darwin.write(fd, $0.baseAddress!, $0.count) }

            var out = Data()
            var chunk = [UInt8](repeating: 0, count: 1024)
            while true {
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n <= 0 { break }
                out.append(contentsOf: chunk[0..<n])
                if out.contains(0x0A) { break }
            }
            return String(data: out, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        // 20a: Request #1 -> manual allow + session auto-allow
        let reply1Sem = DispatchSemaphore(value: 0)
        final class ReplyBox: @unchecked Sendable { var text: String = "" }
        let r1 = ReplyBox()
        DispatchQueue.global().async {
            r1.text = sendClientRequest(#"{"id":"req-1","agent":"antigravity","sessionId":"s1","projectName":"Demo","toolName":"run_command","summary":"ls -la"}"#)
            reply1Sem.signal()
        }
        try assertEqual(reqSem.wait(timeout: .now() + .seconds(2)), .success, "Should receive req-1")
        box.lock.lock()
        let firstReq = box.received.first
        box.lock.unlock()
        try assertEqual(firstReq?.toolName, "run_command")
        try assertEqual(firstReq?.projectName, "Demo")
        server.resolve(requestID: "req-1", decision: .allow, allowSessionKey: "gemini:s1:run_command")
        try assertEqual(reply1Sem.wait(timeout: .now() + .seconds(2)), .success, "Client 1 should receive reply")
        try assertTrue(r1.text.contains("\"allow\""), "Client 1 should get allow decision, got: \(r1.text)")

        // 20b: Request #2 same session & tool -> auto-allowed immediately without prompting
        let reply2 = sendClientRequest(#"{"id":"req-2","agent":"antigravity","sessionId":"s1","projectName":"Demo","toolName":"run_command","summary":"pwd"}"#)
        try assertTrue(reply2.contains("\"allow\""), "Client 2 should be auto-allowed, got: \(reply2)")
        box.lock.lock()
        let countAfterAuto = box.received.count
        box.lock.unlock()
        try assertEqual(countAfterAuto, 1, "Auto-allowed request should not prompt UI again")

        // 20c: Request #3 pending -> server.shutdown() must fail-open with passthrough
        let reply3Sem = DispatchSemaphore(value: 0)
        let r3 = ReplyBox()
        DispatchQueue.global().async {
            r3.text = sendClientRequest(#"{"id":"req-3","agent":"claude","sessionId":"s2","projectName":"Api","toolName":"write_file","summary":"a.txt"}"#)
            reply3Sem.signal()
        }
        try assertEqual(reqSem.wait(timeout: .now() + .seconds(2)), .success, "Should receive req-3")
        server.shutdown()
        try assertEqual(reply3Sem.wait(timeout: .now() + .seconds(2)), .success, "Client 3 should unblock on shutdown")
        try assertTrue(r3.text.contains("\"passthrough\""), "Shutdown must fail-open with passthrough, got: \(r3.text)")
        try assertTrue(!FileManager.default.fileExists(atPath: server.socketURL.path), "approval.sock should be unlinked on shutdown")
        print("PASS: ApprovalServer Unix socket round-trip, auto-allow & fail-open shutdown")
    }

    // 21. Agent askingQuestion phase, session priority & AlertEvaluator questionAsked alerts
    do {
        let now = Date(timeIntervalSince1970: 1_797_470_000)
        let ts = Int(now.timeIntervalSince1970)

        let askJSON = #"{"event":"PreToolUse","phase":"askingQuestion","tool":"ask_question","question":"GitHub deposu herkese açık mı olsun?","questionCount":2,"running":false,"timestamp":\#(ts)}"#.data(using: .utf8)!
        // Must remain active even after 10 minutes waiting for user input
        let parsedAsk = HookBridgeManager.parseActivityJSON(data: askJSON, now: now.addingTimeInterval(600))
        try assertEqual(parsedAsk?.phase, .askingQuestion)
        try assertEqual(parsedAsk?.isRunning, false)
        try assertEqual(parsedAsk?.questionText, "GitHub deposu herkese açık mı olsun?")
        try assertEqual(parsedAsk?.questionCount, 2)
        try assertEqual(parsedAsk?.label, "Soru soruyor · GitHub deposu herkese açık mı olsun?")

        // Expires cleanly after 30 minutes
        let expiredAsk = HookBridgeManager.parseActivityJSON(data: askJSON, now: now.addingTimeInterval(1900))
        try assertEqual(expiredAsk?.phase, .idle)

        // Session ordering: askingQuestion outranks thinking
        let sessJSON = """
        {
          "antigravity:a": {"id":"antigravity:a","agent":"antigravity","sessionId":"a","projectName":"ProjA","phase":"thinking","updatedAt":\(ts)},
          "antigravity:b": {"id":"antigravity:b","agent":"antigravity","sessionId":"b","projectName":"ProjB","phase":"askingQuestion","question":"Devam edeyim mi?","updatedAt":\(ts - 5)}
        }
        """.data(using: .utf8)!
        let parsedSessions = HookBridgeManager.parseSessionsJSON(data: sessJSON, now: now)
        try assertEqual(parsedSessions.count, 2)
        try assertEqual(parsedSessions[0].id, "antigravity:b")
        try assertEqual(parsedSessions[0].phase, .askingQuestion)
        try assertEqual(parsedSessions[0].questionText, "Devam edeyim mi?")

        // AlertEvaluator emits questionAsked once & deduplicates
        var eval = AlertEvaluator(startupDate: now.addingTimeInterval(-10))
        let qEvent = eval.evaluateActivity(for: .gemini, activity: parsedAsk, enabled: true, notifyQuestions: true)
        try assertEqual(qEvent?.title, "Antigravity Soru Soruyor")
        try assertEqual(qEvent?.kind, .questionAsked(question: "GitHub deposu herkese açık mı olsun?", questionCount: 2))
        try assertTrue(eval.evaluateActivity(for: .gemini, activity: parsedAsk, enabled: true, notifyQuestions: true) == nil, "Duplicate question alert deduplicated")

        // End-of-turn plain-text question on Stop
        let stopWithQ = LiveActivity(
            phase: .completed,
            isRunning: false,
            label: "Soru soruyor · Devam edelim mi?",
            questionText: "Devam edelim mi?",
            lastTurnTokens: 1200,
            lastTurnDurationSeconds: 8,
            updatedAt: now.addingTimeInterval(30)
        )
        let stopQEvent = eval.evaluateActivity(for: .gemini, activity: stopWithQ, enabled: true, notifyQuestions: true)
        try assertEqual(stopQEvent?.title, "Antigravity Soru Soruyor")
        try assertEqual(stopQEvent?.kind, .questionAsked(question: "Devam edelim mi?", questionCount: 1))
        print("PASS: Agent askingQuestion phase, session priority & question alerts")
    }

    // 22. GitStatusInspector porcelain v2 parsing (normal branch + detached HEAD)
    do {
        let porcelain = """
        # branch.oid 1234567890abcdef
        # branch.head feat/notch-analytics
        1 .M N... 100644 100644 100644 abc def Sources/App.swift
        1 A. N... 100644 100644 100644 abc def Sources/New.swift
        ? untracked.txt
        """
        let st = GitStatusInspector.parsePorcelainV2(porcelain)
        try assertEqual(st?.branch, "feat/notch-analytics")
        try assertEqual(st?.changedFiles, 3)

        let detached = """
        # branch.oid 9abcdef012345678
        # branch.head (detached)
        """
        let stDetached = GitStatusInspector.parsePorcelainV2(detached)
        try assertEqual(stDetached?.branch, "@9abcdef")
        try assertEqual(stDetached?.changedFiles, 0)
        print("PASS: GitStatusInspector porcelain v2 parsing")
    }

    // 23. UsageAnalyticsScanner 7-day bucketing, top models & cost estimates
    do {
        let now = Date(timeIntervalSince1970: 1_797_480_000)
        let records = [
            AnalyticsTokenRecord(timestamp: now.addingTimeInterval(-3600), agent: .gemini, model: "gemini-3-pro", inputTokens: 100_000, outputTokens: 20_000, cachedTokens: 50_000),
            AnalyticsTokenRecord(timestamp: now.addingTimeInterval(-2 * 86400), agent: .claude, model: "claude-opus-5-5", inputTokens: 50_000, outputTokens: 10_000, cachedTokens: 0),
            AnalyticsTokenRecord(timestamp: now.addingTimeInterval(-10 * 86400), agent: .codex, model: "gpt-5.3-codex", inputTokens: 999_999, outputTokens: 0) // older than 7 days -> excluded
        ]
        let summary = UsageAnalyticsScanner.aggregate(records: records, scannedFilesCount: 3, now: now)
        try assertEqual(summary.days.count, 7)
        try assertEqual(summary.todayTokens, 120_000)
        try assertEqual(summary.weekTokens, 180_000)
        try assertEqual(summary.topModels.count, 2)
        try assertEqual(summary.topModels[0].model, "gemini-3-pro")
        try assertEqual(summary.topModels[0].tokens, 120_000)
        try assertTrue(summary.estimatedWeekCostUSD > 1.0, "Blended weekly cost estimate should be > $1")
        print("PASS: UsageAnalyticsScanner 7-day aggregation & cost estimation")
    }

    // 24. Privacy mode & question notification preference compatibility
    do {
        let legacy = #"{"hoverToExpand":true,"refreshIntervalSeconds":60,"showMenuBarIcon":true,"claudeKeychainEnabled":false}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: legacy)
        try assertEqual(decoded.privacyModeEnabled, false)
        try assertEqual(decoded.notifyAgentQuestions, true)

        var updated = decoded
        updated.privacyModeEnabled = true
        updated.notifyAgentQuestions = false
        let rt = try JSONDecoder().decode(AppPreferences.self, from: try JSONEncoder().encode(updated))
        try assertEqual(rt.privacyModeEnabled, true)
        try assertEqual(rt.notifyAgentQuestions, false)
        print("PASS: Privacy mode & question notification preferences compatibility")
    }
}

do {
    try runAllTests()
    print("ALL 24 TESTS PASSED")
} catch {
    fputs("TEST FAILED: \(error)\n", stderr)
    exit(1)
}
