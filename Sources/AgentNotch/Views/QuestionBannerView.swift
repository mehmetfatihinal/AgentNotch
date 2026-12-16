import AgentNotchCore
import SwiftUI

struct QuestionBannerView: View {
    let prompt: AgentQuestionPrompt
    let compact: Bool
    let onReply: () -> Void
    let onDismiss: () -> Void

    private static let accentPurple = Color(red: 0.56, green: 0.52, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 8) {
            headerRow

            if let question = prompt.question, !question.isEmpty {
                Text(question)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(Self.accentPurple.opacity(0.24), lineWidth: 0.6)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onReply)
                    .help(question)
            }

            footerRow
        }
        .padding(.horizontal, compact ? 12 : 11)
        .padding(.vertical, compact ? 9 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if !compact {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Self.accentPurple.opacity(0.10))
            }
        }
        .glassEffect(
            compact ? .identity : .regular.tint(Self.accentPurple.opacity(0.18)),
            in: .rect(cornerRadius: 15)
        )
        .overlay {
            if !compact {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Self.accentPurple.opacity(0.36), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "questionmark.bubble.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Self.accentPurple)
                .symbolEffect(.pulse)

            Text("\(prompt.agent.shortName) soru soruyor")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)

            if let proj = prompt.projectName, !proj.isEmpty, proj != "~" {
                Text(proj)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Self.accentPurple)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Self.accentPurple.opacity(0.20), in: Capsule(style: .continuous))
                    .lineLimit(1)
            }

            if let count = prompt.questionCount, count > 1 {
                Text("\(count) soru")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.white.opacity(0.14), in: Capsule(style: .continuous))
            }

            Spacer(minLength: 4)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Kartı gizle")
        }
    }

    private var footerRow: some View {
        HStack(spacing: 8) {
            Text(prompt.isBlocking ? "Devam etmek için yanıtınızı bekliyor" : "Yanıtlamak için terminale geçin")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.66))
                .lineLimit(1)

            Spacer(minLength: 4)

            Button(action: onReply) {
                Label("Yanıtla", systemImage: "arrow.up.forward.app")
                    .font(.system(size: 10.5, weight: .bold))
            }
            .buttonStyle(.glassProminent)
            .tint(Self.accentPurple)
            .controlSize(.small)
        }
    }
}
