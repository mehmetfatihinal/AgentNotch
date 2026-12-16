@testable import AgentNotchCore
import CoreGraphics
import Foundation
import XCTest

final class AgentNotchCoreTests: XCTestCase {
    func testClaudeOAuthParsing() {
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
        XCTAssertEqual(result.planName, "Max")
        XCTAssertEqual(result.quotas.count, 2)
        XCTAssertEqual(result.quotas[0].label, "5 Saatlik")
        XCTAssertEqual(result.quotas[0].usedPercent, 34.5)
        XCTAssertEqual(result.quotas[0].remainingPercent, 65.5)
        XCTAssertEqual(result.quotas[1].label, "7 Günlük")
        XCTAssertEqual(result.quotas[1].remainingPercent, 38.0)
        XCTAssertEqual(result.creditsLabel, "Ek: $4.50 / $20")
    }

    func testClaudeLocalJSONL() throws {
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

        XCTAssertEqual(in5, 1200)
        XCTAssertEqual(out5, 300)
        XCTAssertEqual(cache5, 5500)
        XCTAssertEqual(total24, 7500)
        XCTAssertEqual(total7d, 7500)
        XCTAssertEqual(model, "claude-opus-5-5")

        let accountJSON = """
        {"oauthAccount":{"emailAddress":"dev@example.com","organizationType":"claude_pro"}}
        """.data(using: .utf8)!
        let acct = ClaudeProvider.parseLocalAccountInfo(data: accountJSON)
        XCTAssertEqual(acct?.email, "dev@example.com")
        XCTAssertEqual(acct?.planName, "Pro")
    }

    func testCodexWhamUsageParsing() {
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
        XCTAssertEqual(snapshot.planName, "Plus")
        XCTAssertEqual(snapshot.quotas.count, 2)
        XCTAssertEqual(snapshot.quotas[0].label, "5 Saatlik")
        XCTAssertEqual(snapshot.quotas[0].remainingPercent, 78.0)
        XCTAssertEqual(snapshot.quotas[1].label, "7 Günlük")
        XCTAssertEqual(snapshot.quotas[1].remainingPercent, 85.0)

        let maxedJSON = """
        {"plan_type":"free","rate_limit":{"primary_window":{"used_percent":100.0,"limit_window_seconds":2592000,"reset_at":\(futureReset)}}}
        """.data(using: .utf8)!
        let maxedSnapshot = CodexProvider.parseWhamUsageJSON(data: maxedJSON, now: now)
        XCTAssertEqual(maxedSnapshot.quotas.first?.remainingPercent, 0.0)
        XCTAssertEqual(maxedSnapshot.note, "Dönemlik limit doldu (canlı OAuth)")
    }

    func testCodexExpiredWindowReset() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pastReset = Int(now.addingTimeInterval(-300).timeIntervalSince1970)
        let rollout = """
        {"type":"turn_context","payload":{"model":"gpt-5.3-codex"}}
        {"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":500,"total_tokens":10500}},"rate_limits":{"plan_type":"free","primary":{"used_percent":98.0,"window_minutes":43200,"resets_at":\(pastReset)}}}}
        """.data(using: .utf8)!

        let snapshot = CodexProvider.parseRolloutJSONL(data: rollout, now: now)
        XCTAssertNotNil(snapshot)
        XCTAssertEqual(snapshot?.planName, "Free")
        XCTAssertEqual(snapshot?.tokens?.activeModel, "gpt-5.3-codex")
        XCTAssertEqual(snapshot?.tokens?.totalTokens, 10500)
        XCTAssertEqual(snapshot?.quotas.first?.label, "30 Günlük")
        XCTAssertEqual(snapshot?.quotas.first?.usedPercent, 0)
        XCTAssertEqual(snapshot?.quotas.first?.remainingPercent, 100)
        XCTAssertEqual(snapshot?.note?.contains("sıfırlandı"), true)
    }

    func testGeminiQuotaBuckets() {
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
        XCTAssertEqual(quotas.count, 2)
        XCTAssertEqual(quotas[0].label, "Gemini Pro")
        XCTAssertEqual(Int(quotas[0].remainingPercent.rounded()), 72)
        XCTAssertEqual(quotas[1].label, "Gemini Flash")
        XCTAssertEqual(Int(quotas[1].remainingPercent.rounded()), 94)
    }

    func testNotchGeometryCalculation() {
        let notchedInput = ScreenGeometryInput(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            safeAreaTop: 37,
            auxTopLeft: CGRect(x: 0, y: 945, width: 656, height: 37),
            auxTopRight: CGRect(x: 856, y: 945, width: 656, height: 37)
        )
        let notched = NotchGeometry.compute(from: notchedInput)
        XCTAssertTrue(notched.hasPhysicalNotch)
        XCTAssertEqual(notched.notchWidth, 200)
        XCTAssertEqual(notched.notchHeight, 37)
        XCTAssertEqual(notched.collapsedFrame.maxY, 982)
        XCTAssertEqual(notched.collapsedFrame.width, 316)

        let expanded = notched.expandedFrame(height: 410)
        XCTAssertEqual(expanded.width, 432)
        XCTAssertEqual(expanded.height, 410)
        XCTAssertEqual(expanded.maxY, 982)
        XCTAssertLessThanOrEqual(abs(expanded.midX - 756), 1)

        let externalInput = ScreenGeometryInput(
            frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            safeAreaTop: 0
        )
        let external = NotchGeometry.compute(from: externalInput)
        XCTAssertFalse(external.hasPhysicalNotch)
        XCTAssertEqual(external.notchWidth, NotchGeometry.syntheticNotchWidth)
        XCTAssertEqual(external.collapsedFrame.maxY, 1080)
        XCTAssertEqual(external.expandedFrame(height: 410).maxY, 1080)
    }

    func testTurkishFormatters() {
        let now = Date(timeIntervalSince1970: 1_797_440_000)
        XCTAssertEqual(TurkishFormatters.formatResetCountdown(to: now.addingTimeInterval(-5), now: now), "Yenileniyor")
        XCTAssertEqual(TurkishFormatters.formatResetCountdown(to: now.addingTimeInterval(25 * 60), now: now), "25 dk sonra")
        XCTAssertEqual(TurkishFormatters.formatResetCountdown(to: now.addingTimeInterval(2 * 3600 + 14 * 60), now: now), "2 sa 14 dk sonra")
        XCTAssertEqual(TurkishFormatters.formatResetCountdown(to: now.addingTimeInterval(26 * 3600), now: now), "1 gün 2 sa sonra")

        XCTAssertEqual(TurkishFormatters.formatTokenCount(850), "850")
        XCTAssertEqual(TurkishFormatters.formatTokenCount(45_300), "45.3K")
        XCTAssertEqual(TurkishFormatters.formatTokenCount(1_250_000), "1.2M")
        XCTAssertEqual(TurkishFormatters.formatPercent(64.4), "%64")
    }

    func testAgyUsageJSONParsing() {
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
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!
        let parsed = GeminiProvider.parseAgyUsageJSON(data: agyJSON, now: now)
        XCTAssertEqual(parsed?.quotas.count, 2)
        XCTAssertEqual(parsed?.quotas[0].label, "Gemini (5 Saatlik)")
        XCTAssertEqual(Int((parsed?.quotas[0].remainingPercent ?? 0).rounded()), 84)
    }

    func testClaudeStatusLineParsing() {
        let now = Date(timeIntervalSince1970: 1_797_440_000)
        let futureReset = Int(now.addingTimeInterval(7200).timeIntervalSince1970)
        let json = """
        {"model":{"display_name":"Claude Opus 5.5"},"context_window":{"used_percentage":22.5},"cost":{"total_cost_usd":0.42},"rate_limits":{"five_hour":{"used_percentage":34.0,"resets_at":\(futureReset)}}}
        """.data(using: .utf8)!
        let sl = ClaudeProvider.parseStatusLineJSON(data: json, now: now)
        XCTAssertEqual(sl?.modelDisplayName, "Claude Opus 5.5")
        XCTAssertEqual(sl?.quotas.first?.remainingPercent, 66.0)
    }

    func testPreferencesBackwardCompatibility() throws {
        let legacyJSON = #"{"hoverToExpand":true,"refreshIntervalSeconds":60,"showMenuBarIcon":true,"claudeKeychainEnabled":false}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: legacyJSON)
        XCTAssertEqual(decoded.enabledAgents, Set(AgentKind.allCases))

        var custom = decoded
        custom.enabledAgents = [.gemini]
        let rt = try JSONDecoder().decode(AppPreferences.self, from: try JSONEncoder().encode(custom))
        XCTAssertEqual(rt.enabledAgents, [.gemini])
    }

    func testActivityPhaseTransitions() {
        let now = Date(timeIntervalSince1970: 1_797_450_000)
        let ts = Int(now.timeIntervalSince1970)
        let thinkingData = #"{"event":"PreInvocation","phase":"thinking","running":true,"timestamp":\#(ts)}"#.data(using: .utf8)!
        XCTAssertEqual(HookBridgeManager.parseActivityJSON(data: thinkingData, now: now.addingTimeInterval(3))?.phase, .thinking)

        let stopData = #"{"event":"Stop","phase":"completed","running":false,"timestamp":\#(ts)}"#.data(using: .utf8)!
        XCTAssertEqual(HookBridgeManager.parseActivityJSON(data: stopData, now: now.addingTimeInterval(5))?.phase, .completed)
        XCTAssertEqual(HookBridgeManager.parseActivityJSON(data: stopData, now: now.addingTimeInterval(45))?.phase, .idle)
    }
}
