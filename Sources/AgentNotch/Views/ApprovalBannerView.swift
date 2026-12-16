import AgentNotchCore
import SwiftUI

struct ApprovalBannerView: View {
    let request: ToolApprovalRequest
    let queueCount: Int
    let compact: Bool
    var privacyMode: Bool = false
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

            Text("\(request.agent.shortName) · \(privacyMode ? "Gizli Proje" : request.projectName)")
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
        let displayText = privacyMode ? "Komut içeriği gizlendi (Gizlilik Modu)" : request.summary
        return Text(displayText)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(privacyMode ? .white.opacity(0.60) : .white.opacity(0.92))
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
            .help(displayText)
    }

    private var actionRow: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    onDecision(.deny, false)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Reddet")
                            .font(.system(size: 10.5, weight: .semibold))
                        keyHint("N")
                    }
                    .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.42))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("Reddet (N / Esc · Global: ⌥⌫)")

                Button {
                    onDecision(.ask, false)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "terminal")
                            .font(.system(size: 10, weight: .semibold))
                        keyHint("T")
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("Onayı terminalde sor (T · Global: ⌥⇧T)")

                Spacer(minLength: 2)

                Button {
                    onDecision(.allow, true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Oturum")
                            .font(.system(size: 10.5, weight: .semibold))
                        keyHint("S")
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("Bu oturumda '\(request.toolName)' aracına her zaman izin ver (S · Global: ⌥⇧↵)")

                Button {
                    onDecision(.allow, false)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("İzin Ver")
                            .font(.system(size: 10.5, weight: .bold))
                        keyHint("↵")
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(.green)
                .controlSize(.small)
                .help("İzin Ver (Y / ↵ · Global: ⌥↵)")
            }
        }
    }

    private func keyHint(_ key: String) -> some View {
        Text(key)
            .font(.system(size: 8.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white.opacity(0.68))
            .padding(.horizontal, 3.5)
            .padding(.vertical, 0.5)
            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
    }
}
