import AgentNotchCore
import SwiftUI

struct ApprovalBannerView: View {
    let request: ToolApprovalRequest
    let queueCount: Int
    let compact: Bool
    let onDecision: (ToolApprovalDecision, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 9) {
            headerRow
            summaryBox
            actionRow
        }
        .padding(.horizontal, compact ? 12 : 11)
        .padding(.vertical, compact ? 10 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if !compact {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Color.orange.opacity(0.08))
            }
        }
        .glassEffect(
            compact ? .identity : .regular.tint(Color.orange.opacity(0.16)),
            in: .rect(cornerRadius: 15)
        )
        .overlay {
            if !compact {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Color.orange.opacity(0.32), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.orange)
                .symbolEffect(.pulse)

            Text("\(request.agent.shortName) · \(request.projectName)")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)

            Text(request.toolName)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.orange)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.20), in: Capsule(style: .continuous))
                .lineLimit(1)

            Spacer(minLength: 4)

            if queueCount > 1 {
                Text("+\(queueCount - 1)")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.14), in: Capsule(style: .continuous))
                    .monospacedDigit()
            }
        }
    }

    private var summaryBox: some View {
        Text(request.summary)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.92))
            .lineLimit(2)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
            )
            .help(request.summary)
    }

    private var actionRow: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    onDecision(.deny, false)
                } label: {
                    Label("Reddet", systemImage: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.42))
                }
                .buttonStyle(.glass)
                .controlSize(.small)

                Button {
                    onDecision(.ask, false)
                } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("Onayı terminalde sor")

                Spacer(minLength: 2)

                Button {
                    onDecision(.allow, true)
                } label: {
                    Label("Oturum", systemImage: "checkmark.shield")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("Bu oturumda '\(request.toolName)' aracına her zaman izin ver")

                Button {
                    onDecision(.allow, false)
                } label: {
                    Label("İzin Ver", systemImage: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                }
                .buttonStyle(.glassProminent)
                .tint(.green)
                .controlSize(.small)
            }
        }
    }
}
