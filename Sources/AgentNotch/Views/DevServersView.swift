import AgentNotchCore
import AppKit
import SwiftUI

/// Displays local development servers listening on ports 3000–9999 with Open, Copy URL, and Stop controls.
struct DevServersView: View {
    @Bindable var coordinator: UsageCoordinator
    @State private var copiedPort: Int?

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack {
                    Text("Yerel Dev Sunucuları (3000–9999)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        Task { await coordinator.refreshDevServers() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    .help("Portları Tara")
                }

                if coordinator.isScanningServers && coordinator.devServers.isEmpty {
                    ProgressView("Taranıyor...")
                        .controlSize(.small)
                        .padding(.vertical, 24)
                } else if coordinator.devServers.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "network.slash")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary)
                        Text("Aktif yerel sunucu bulunamadı")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .glassEffect(.regular, in: .rect(cornerRadius: 14))
                } else {
                    GlassEffectContainer(spacing: 8) {
                        VStack(spacing: 8) {
                            ForEach(coordinator.devServers) { server in
                                serverRow(server)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 4)
        }
        .scrollIndicators(.hidden)
        .task {
            await coordinator.refreshDevServers()
        }
    }

    private func serverRow(_ server: LocalDevServer) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.green)
                .frame(width: 7, height: 7)
                .shadow(color: .green.opacity(0.6), radius: 3)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(":\(server.port)")
                        .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                    Text(server.processName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text("PID \(server.pid) · \(server.url.absoluteString)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Button {
                    NSWorkspace.shared.open(server.url)
                } label: {
                    Image(systemName: "safari")
                        .font(.system(size: 10.5))
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                .help("Tarayıcıda Aç")

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(server.url.absoluteString, forType: .string)
                    copiedPort = server.port
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        if copiedPort == server.port { copiedPort = nil }
                    }
                } label: {
                    Image(systemName: copiedPort == server.port ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10))
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                .help("URL Kopyala")

                Button(role: .destructive) {
                    coordinator.stopDevServer(server)
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                .help("Sunucuyu Durdur (SIGTERM)")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 13))
    }
}
