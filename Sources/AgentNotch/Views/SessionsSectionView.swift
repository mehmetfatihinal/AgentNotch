import AgentNotchCore
import AppKit
import SwiftUI

struct SessionsSectionView: View {
    let sessions: [AgentSessionInfo]
    var gitStatuses: [String: SessionGitStatus] = [:]
    var privacyMode: Bool = false
    var dotTheme: ThinkingDotTheme = .orange
    var dotSpeed: Double = 1.0
    var dotScale: Double = 1.0
    var isVisible: Bool = true
    let onFocusClientApp: (AgentKind) -> Void
    var onFetchDiffStat: ((String) async -> String?)? = nil

    @State private var expandedDiffSessionID: String? = nil
    @State private var diffStatCache: [String: String] = [:]
    @State private var loadingDiffSessionID: String? = nil

    private var runningCount: Int {
        sessions.filter { $0.isRunning }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            headerRow

            if isVisible && runningCount > 0 {
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    sessionListCard(now: context.date)
                }
            } else {
                sessionListCard(now: Date())
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.stack.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Oturumlar")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)

            if runningCount > 0 {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 5.5, height: 5.5)
                    Text("\(runningCount) aktif")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.orange.opacity(0.16), in: Capsule(style: .continuous))
            }

            Spacer()

            Text("\(sessions.count) terminal")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary.opacity(0.85))
                .monospacedDigit()
        }
        .padding(.horizontal, 2)
    }

    private func sessionListCard(now: Date) -> some View {
        VStack(spacing: 0) {
            let shown = Array(sessions.prefix(5))
            ForEach(Array(shown.enumerated()), id: \.element.id) { idx, session in
                sessionRow(session, index: idx + 1, now: now)
                if idx < shown.count - 1 {
                    Divider()
                        .overlay(Color.white.opacity(0.08))
                        .padding(.horizontal, 10)
                }
            }
        }
        .padding(.vertical, 4)
        .glassEffect(.regular, in: .rect(cornerRadius: 15))
    }

    private func sessionRow(_ session: AgentSessionInfo, index: Int, now: Date) -> some View {
        let accent = session.agent.accentColor
        let gitStatus = session.cwd.flatMap { gitStatuses[$0] }
        let isDiffOpen = (expandedDiffSessionID == session.id)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                statusIndicator(for: session, accent: accent)
                    .frame(width: 24, alignment: .center)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(privacyMode ? "Oturum #\(index)" : session.projectName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(session.agent.shortName)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(accent.opacity(0.16), in: Capsule(style: .continuous))

                        if let gitStatus {
                            gitBadge(status: gitStatus, session: session, isOpen: isDiffOpen)
                        } else if !privacyMode, let model = session.model, !model.isEmpty {
                            Text(compactModelName(model))
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Text(subtitleText(for: session, now: now))
                        .font(.system(size: 9.5, weight: session.isRunning ? .medium : .regular))
                        .foregroundStyle(subtitleColor(for: session, accent: accent))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)

                if session.phase == .askingQuestion {
                    Text("Soru")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.56, green: 0.52, blue: 1.0))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.56, green: 0.52, blue: 1.0).opacity(0.18), in: Capsule(style: .continuous))
                } else if session.isRunning, let started = session.turnStartedAt {
                    Text(formatElapsed(from: started, now: now))
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(session.phase == .waitingApproval ? .orange : accent)
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (session.phase == .waitingApproval ? Color.orange : accent).opacity(0.15),
                            in: Capsule(style: .continuous)
                        )
                } else if !privacyMode, let cwd = session.cwd, !cwd.isEmpty {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: cwd)])
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("Finder'da göster: \(cwd)")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                onFocusClientApp(session.agent)
            }

            if isDiffOpen && !privacyMode {
                Group {
                    if loadingDiffSessionID == session.id {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("git diff --stat okunuyor...")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else if let stat = diffStatCache[session.id] {
                        Text(stat)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.leading, 32)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func gitBadge(status: SessionGitStatus, session: AgentSessionInfo, isOpen: Bool) -> some View {
        let isDirty = status.changedFiles > 0
        let tint: Color = isDirty ? .orange : .green
        return Button {
            guard !privacyMode, let cwd = session.cwd else { return }
            if isOpen {
                withAnimation(.easeInOut(duration: 0.16)) {
                    expandedDiffSessionID = nil
                }
                return
            }
            withAnimation(.easeInOut(duration: 0.16)) {
                expandedDiffSessionID = session.id
            }
            loadingDiffSessionID = session.id
            Task {
                let text = await onFetchDiffStat?(cwd)
                diffStatCache[session.id] = text ?? "Değişiklik bulunamadı"
                if loadingDiffSessionID == session.id {
                    loadingDiffSessionID = nil
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(privacyMode ? "git" : status.branch)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                if isDirty {
                    Text("±\(status.changedFiles)")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1)
            .background(tint.opacity(isOpen ? 0.28 : 0.15), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help(privacyMode ? "Git durumu" : "git diff --stat önizlemesi (\(status.branch))")
    }

    @ViewBuilder
    private func statusIndicator(for session: AgentSessionInfo, accent: Color) -> some View {
        switch session.phase {
        case .waitingApproval:
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.orange)
        case .askingQuestion:
            Image(systemName: "questionmark.bubble.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color(red: 0.56, green: 0.52, blue: 1.0))
        case .thinking, .usingTool:
            ThinkingDotsLottieView(
                width: 20 * min(1.1, dotScale),
                height: 8 * min(1.1, dotScale),
                color: dotTheme.resolvedColor(agentAccent: accent),
                speed: dotSpeed,
                isAnimating: isVisible
            )
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.green)
        case .idle:
            Circle()
                .fill(accent.opacity(0.65))
                .frame(width: 6.5, height: 6.5)
        }
    }

    private func subtitleText(for session: AgentSessionInfo, now: Date) -> String {
        switch session.phase {
        case .waitingApproval:
            if let tool = session.toolName {
                return "Onay bekliyor · \(tool)"
            }
            return "Onay bekliyor"
        case .askingQuestion:
            if !privacyMode, let q = session.questionText, !q.isEmpty {
                return "Soru soruyor · \(q)"
            }
            return "Soru soruyor"
        case .usingTool:
            if let tool = session.toolName {
                return "Çalışıyor · \(tool)"
            }
            return "Düşünüyor..."
        case .thinking:
            return "Düşünüyor..."
        case .completed, .idle:
            var parts: [String] = []
            if let tok = session.lastTurnTokens, tok > 0 {
                parts.append("🔥 \(TurkishFormatters.formatTokenCount(tok))")
            }
            if let dur = session.lastTurnDurationSeconds, dur > 0 {
                parts.append("\(dur)s")
            }
            parts.append(TurkishFormatters.formatRelativeUpdate(from: session.updatedAt, now: now))
            return parts.joined(separator: " · ")
        }
    }

    private func subtitleColor(for session: AgentSessionInfo, accent: Color) -> Color {
        switch session.phase {
        case .waitingApproval: return .orange
        case .askingQuestion: return Color(red: 0.56, green: 0.52, blue: 1.0)
        case .thinking, .usingTool: return accent
        case .completed: return .green
        case .idle: return .secondary
        }
    }

    private func formatElapsed(from start: Date, now: Date) -> String {
        let secs = max(0, Int(now.timeIntervalSince(start)))
        let mins = secs / 60
        let rem = secs % 60
        return String(format: "%d:%02d", mins, rem)
    }

    private func compactModelName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "models/", with: "")
            .replacingOccurrences(of: "-preview", with: "")
        if cleaned.count <= 20 { return cleaned }
        return String(cleaned.prefix(19)) + "…"
    }
}
