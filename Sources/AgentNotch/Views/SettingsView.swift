import AgentNotchCore
import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance
    case behavior
    case notifications
    case agents

    var id: String { rawValue }

    var label: String {
        switch self {
        case .appearance: return "Görünüm"
        case .behavior: return "Davranış"
        case .notifications: return "Bildirim"
        case .agents: return "Ajanlar"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: return "paintbrush"
        case .behavior: return "slider.horizontal.3"
        case .notifications: return "bell.badge"
        case .agents: return "cpu"
        }
    }
}

struct SettingsView: View {
    @Bindable var coordinator: UsageCoordinator
    let onClose: () -> Void
    let onTestNotification: (NotificationSoundPreset, Double) -> Void

    @State private var selectedTab: SettingsTab = .appearance
    @State private var apiKeyInputs: [AgentKind: String] = [:]
    @State private var savedFlags: [AgentKind: Bool] = [:]
    @State private var launchAtLogin: Bool = false
    @State private var feedbackMessage: String?
    @Namespace private var tabNS

    var body: some View {
        VStack(spacing: 8) {
            header
            tabBar

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch selectedTab {
                    case .appearance:
                        appearanceTab
                    case .behavior:
                        behaviorTab
                    case .notifications:
                        notificationsTab
                    case .agents:
                        agentsTab
                    }

                    if let feedbackMessage {
                        Text(feedbackMessage)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }

                    footerActions
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 6)
            }
            .scrollIndicators(.hidden)
        }
        .onAppear {
            refreshSavedFlags()
            launchAtLogin = LaunchAtLoginManager.isEnabled
        }
    }

    // MARK: - Header & Tabs

    private var header: some View {
        HStack {
            Text("Ayarlar Stüdyosu")
                .font(.system(size: 13.5, weight: .semibold))
            Spacer()
            Button("Bitti") {
                onClose()
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    private var tabBar: some View {
        GlassEffectContainer(spacing: 5) {
            HStack(spacing: 5) {
                ForEach(SettingsTab.allCases) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                            selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 10, weight: .semibold))
                            Text(tab.label)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(
                        isSelected
                            ? .regular.tint(Color.accentColor.opacity(0.28)).interactive()
                            : .regular.interactive(),
                        in: .capsule
                    )
                    .glassEffectID(tab.rawValue, in: tabNS)
                }
            }
        }
    }

    // MARK: - Tab 1: Görünüm & Liquid Glass

    private var appearanceTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 9) {
                sectionTitle("Liquid Glass & Şekil")

                sliderRow(
                    title: "Cam koyuluğu",
                    valueText: "%\(Int((coordinator.preferences.glassDarkness * 100).rounded()))",
                    value: $coordinator.preferences.glassDarkness,
                    range: 0.15...0.95
                )

                sliderRow(
                    title: "Üst çentik omuzu",
                    valueText: "\(Int(coordinator.preferences.topShoulderRadius.rounded()))pt",
                    value: $coordinator.preferences.topShoulderRadius,
                    range: 8...28
                )

                sliderRow(
                    title: "Alt köşe yuvarlaklığı",
                    valueText: "\(Int(coordinator.preferences.bottomCornerRadius.rounded()))pt",
                    value: $coordinator.preferences.bottomCornerRadius,
                    range: 14...36
                )

                sliderRow(
                    title: "Kenar parıltısı (Rim)",
                    valueText: coordinator.preferences.rimGlowOpacity < 0.01 ? "Kapalı" : "%\(Int((coordinator.preferences.rimGlowOpacity * 100).rounded()))",
                    value: $coordinator.preferences.rimGlowOpacity,
                    range: 0.0...0.45
                )

                HStack {
                    Text("Panel genişliği")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("", selection: $coordinator.preferences.hudWidthPreset) {
                        ForEach(HUDWidthPreset.allCases) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 196)
                }
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    sectionTitle("Düşünme Animasyonu (3Dots)")
                    Spacer()
                    ThinkingDotsLottieView(
                        width: 28 * coordinator.preferences.thinkingDotScale,
                        height: 10 * coordinator.preferences.thinkingDotScale,
                        color: coordinator.preferences.thinkingDotTheme.resolvedColor(agentAccent: .blue),
                        speed: coordinator.preferences.thinkingDotSpeed,
                        isAnimating: true
                    )
                }

                HStack {
                    Text("Nokta rengi")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("", selection: $coordinator.preferences.thinkingDotTheme) {
                        ForEach(ThinkingDotTheme.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 120)
                }

                sliderRow(
                    title: "Animasyon hızı",
                    valueText: String(format: "%.1fx", coordinator.preferences.thinkingDotSpeed),
                    value: $coordinator.preferences.thinkingDotSpeed,
                    range: 0.6...1.8
                )

                sliderRow(
                    title: "Nokta boyutu",
                    valueText: String(format: "%.1fx", coordinator.preferences.thinkingDotScale),
                    value: $coordinator.preferences.thinkingDotScale,
                    range: 0.8...1.4
                )
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Modüller")
                Toggle("Kota tüketim grafiği (Sparkline)", isOn: $coordinator.preferences.showBurnRateSparkline)
                    .font(.system(size: 11.5))
                Toggle("Yerel Dev Sunucuları sekmesi", isOn: $coordinator.preferences.showDevServersTab)
                    .font(.system(size: 11.5))
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
        }
    }

    // MARK: - Tab 2: Davranış & Notch

    private var behaviorTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 9) {
                sectionTitle("Notch & Hover")

                Toggle("Oturum açılışında başlat", isOn: Binding(
                    get: { launchAtLogin },
                    set: { newValue in
                        let result = LaunchAtLoginManager.setEnabled(newValue)
                        launchAtLogin = LaunchAtLoginManager.isEnabled
                        feedbackMessage = result.message
                    }
                ))
                .font(.system(size: 11.5))

                Toggle("Üzerine gelince (Hover) aç", isOn: $coordinator.preferences.hoverToExpand)
                    .font(.system(size: 11.5))

                Toggle("Menü çubuğu simgesi", isOn: $coordinator.preferences.showMenuBarIcon)
                    .font(.system(size: 11.5))

                Toggle("Gizlilik / Sunum modu (ekran paylaşımı)", isOn: $coordinator.preferences.privacyModeEnabled)
                    .font(.system(size: 11.5))

                intSliderRow(
                    title: "Hover açılma gecikmesi",
                    valueText: "\(coordinator.preferences.hoverOpenDelayMs) ms",
                    value: $coordinator.preferences.hoverOpenDelayMs,
                    range: 0...300,
                    step: 10
                )

                intSliderRow(
                    title: "Hover kapanma gecikmesi",
                    valueText: "\(coordinator.preferences.hoverCloseDelayMs) ms",
                    value: $coordinator.preferences.hoverCloseDelayMs,
                    range: 100...800,
                    step: 20
                )

                HStack {
                    Text("Animasyon hissi")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("", selection: $coordinator.preferences.animationStyle) {
                        ForEach(AnimationStylePreset.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 196)
                }
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 9) {
                sectionTitle("Notch İzin Onayı (PreToolUse)")

                Toggle("Notch üzerinden araç onayı", isOn: $coordinator.preferences.notchApprovalEnabled)
                    .font(.system(size: 11.5))

                if coordinator.preferences.notchApprovalEnabled {
                    Toggle("Terminal komutları (run_command / Bash)", isOn: $coordinator.preferences.approvalWatchCommands)
                        .font(.system(size: 11))
                    Toggle("Dosya düzenleme (write / edit / delete)", isOn: $coordinator.preferences.approvalWatchFileEdits)
                        .font(.system(size: 11))
                    Toggle("Alt ajan ve tarayıcı araçları", isOn: $coordinator.preferences.approvalWatchSubagentsAndBrowser)
                        .font(.system(size: 11))
                }

                Text("AgentNotch kapalıysa veya 90 sn yanıt verilmezse terminal normal akışına devam eder. Klavye: Y/↵ İzin · S Oturum · T Terminal · N Reddet (Global: ⌥↵ / ⌥⇧↵ / ⌥⌫).")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 9) {
                sectionTitle("Peek Dili, Tik & Kısayol")

                Toggle("Cevap tamamlandı dili (Peek)", isOn: $coordinator.preferences.showCompletionPeek)
                    .font(.system(size: 11.5))

                if coordinator.preferences.showCompletionPeek {
                    HStack(spacing: 14) {
                        Toggle("🔥 Token", isOn: $coordinator.preferences.peekShowTokens)
                            .font(.system(size: 11))
                        Toggle("⏱ Süre", isOn: $coordinator.preferences.peekShowDuration)
                            .font(.system(size: 11))
                    }

                    sliderRow(
                        title: "Peek görünme süresi",
                        valueText: String(format: "%.1f sn", coordinator.preferences.peekDurationSeconds),
                        value: $coordinator.preferences.peekDurationSeconds,
                        range: 2.0...10.0
                    )
                }

                intSliderRow(
                    title: "Tik (✓) kalma süresi",
                    valueText: "\(coordinator.preferences.checkmarkDurationSeconds) sn",
                    value: $coordinator.preferences.checkmarkDurationSeconds,
                    range: 5...60,
                    step: 5
                )

                HStack {
                    Text("Sağ kulak gösterimi")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("", selection: $coordinator.preferences.rightEarMode) {
                        ForEach(RightEarMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 120)
                }

                HStack {
                    Text("Global kısayol")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("", selection: $coordinator.preferences.hotkeyPreset) {
                        ForEach(GlobalHotkeyPreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 120)
                }

                HStack {
                    Text("Yenileme aralığı")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("", selection: $coordinator.preferences.refreshIntervalSeconds) {
                        ForEach(AppPreferences.refreshOptions, id: \.seconds) { option in
                            Text(option.label).tag(option.seconds)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 120)
                }
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
        }
    }

    // MARK: - Tab 3: Bildirimler & Ses

    private var notificationsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 9) {
                sectionTitle("Kota Uyarı Eşikleri")

                Toggle("Kota uyarıları & sıfırlanma", isOn: $coordinator.preferences.notifyQuotaAlerts)
                    .font(.system(size: 11.5))

                intSliderRow(
                    title: "Uyarı eşiği (Sarı)",
                    valueText: "%\(coordinator.preferences.quotaWarningThreshold)",
                    value: $coordinator.preferences.quotaWarningThreshold,
                    range: 15...40,
                    step: 5
                )

                intSliderRow(
                    title: "Kritik eşik (Kırmızı)",
                    valueText: "%\(coordinator.preferences.quotaCriticalThreshold)",
                    value: $coordinator.preferences.quotaCriticalThreshold,
                    range: 5...20,
                    step: 5
                )
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 9) {
                sectionTitle("Cevap Bildirimi & Ses")

                Toggle("Cevap tamamlandı bildirimi", isOn: $coordinator.preferences.notifyTurnCompleted)
                    .font(.system(size: 11.5))

                Toggle("Ajan soru sorduğunda bildir & notch'ta göster", isOn: $coordinator.preferences.notifyAgentQuestions)
                    .font(.system(size: 11.5))

                Toggle("Sadece arka plandayken bildir", isOn: $coordinator.preferences.notifyOnlyInBackground)
                    .font(.system(size: 11.5))

                intSliderRow(
                    title: "Min. tur süresi filtresi",
                    valueText: coordinator.preferences.minTurnDurationForAlertSeconds == 0
                        ? "Tümü"
                        : "≥ \(coordinator.preferences.minTurnDurationForAlertSeconds) sn",
                    value: $coordinator.preferences.minTurnDurationForAlertSeconds,
                    range: 0...30,
                    step: 2
                )

                HStack(spacing: 6) {
                    Text("Ses seçimi")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("", selection: $coordinator.preferences.completionSound) {
                        ForEach(NotificationSoundPreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 106)

                    Button("Test") {
                        onTestNotification(coordinator.preferences.completionSound, coordinator.preferences.soundVolume)
                        feedbackMessage = "Test bildirimi gönderildi"
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                sliderRow(
                    title: "Ses düzeyi",
                    valueText: "%\(Int((coordinator.preferences.soundVolume * 100).rounded()))",
                    value: $coordinator.preferences.soundVolume,
                    range: 0.1...1.0
                )
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
        }
    }

    // MARK: - Tab 4: Ajanlar, Köprüler & API

    private var agentsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Görünür Ajanlar")
                ForEach(AgentKind.allCases) { kind in
                    let isEnabled = coordinator.preferences.isEnabled(kind)
                    let isLastEnabled = isEnabled && coordinator.enabledKinds.count <= 1
                    Toggle(isOn: Binding(
                        get: { coordinator.preferences.isEnabled(kind) },
                        set: { newValue in
                            coordinator.setAgentEnabled(kind, enabled: newValue)
                        }
                    )) {
                        HStack(spacing: 6) {
                            AgentBrandIconView(kind: kind, size: 13)
                                .frame(width: 15, height: 15)
                            Text(kind.displayName)
                                .font(.system(size: 11.5))
                        }
                    }
                    .disabled(isLastEnabled)
                }

                Toggle("Claude Keychain OAuth izni", isOn: Binding(
                    get: { coordinator.preferences.claudeKeychainEnabled },
                    set: { newValue in
                        if newValue {
                            NSApp.activate(ignoringOtherApps: true)
                        }
                        coordinator.preferences.claudeKeychainEnabled = newValue
                        Task { await coordinator.refreshAll() }
                    }
                ))
                .font(.system(size: 11.5))
                .padding(.top, 2)
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Canlı Hook & StatusLine Köprüsü")
                bridgeRow(
                    title: "Claude Code (statusLine + hooks)",
                    installed: coordinator.isClaudeBridgeInstalled,
                    onInstall: { feedbackMessage = coordinator.installClaudeBridge() },
                    onUninstall: { feedbackMessage = coordinator.uninstallClaudeBridge() }
                )
                bridgeRow(
                    title: "Antigravity (hooks.json · app.agentnotch)",
                    installed: coordinator.isAntigravityBridgeInstalled,
                    onInstall: { feedbackMessage = coordinator.installAntigravityHooks() },
                    onUninstall: { feedbackMessage = coordinator.uninstallAntigravityHooks() }
                )
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Hızlı Klasör Kısayolları")
                HStack(spacing: 6) {
                    quickPathButton("~/.gemini/config", path: "~/.gemini/config")
                    quickPathButton("~/.claude", path: "~/.claude")
                    quickPathButton("hooks.json", path: "~/.gemini/config/hooks.json")
                }
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("İsteğe Bağlı API Anahtarları (Keychain)")
                ForEach(AgentKind.allCases) { kind in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(kind.apiKeyLabel)
                                .font(.system(size: 11, weight: .medium))
                            Spacer()
                            if savedFlags[kind] == true {
                                Text("Kaydedildi")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.green.opacity(0.18), in: Capsule())
                            }
                        }
                        HStack(spacing: 6) {
                            SecureField(
                                savedFlags[kind] == true ? "Yeni anahtar girin..." : "Anahtar yapıştırın...",
                                text: Binding(
                                    get: { apiKeyInputs[kind] ?? "" },
                                    set: { apiKeyInputs[kind] = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))

                            Button("Kaydet") {
                                let val = apiKeyInputs[kind] ?? ""
                                if coordinator.saveAPIKey(val, for: kind) {
                                    apiKeyInputs[kind] = ""
                                    refreshSavedFlags()
                                    feedbackMessage = "\(kind.shortName) anahtarı kaydedildi"
                                }
                            }
                            .buttonStyle(.glassProminent)
                            .controlSize(.small)
                            .disabled((apiKeyInputs[kind] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if savedFlags[kind] == true {
                                Button("Sil", role: .destructive) {
                                    coordinator.deleteAPIKey(for: kind)
                                    refreshSavedFlags()
                                    feedbackMessage = "\(kind.shortName) anahtarı silindi"
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
            .padding(11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
        }
    }

    // MARK: - Footer & Helpers

    private var footerActions: some View {
        HStack(spacing: 8) {
            Button("Varsayılana Sıfırla") {
                coordinator.resetPreferencesToDefaults()
                feedbackMessage = "Görünüm ve davranış ayarları sıfırlandı"
            }
            .buttonStyle(.glass)
            .controlSize(.small)

            Spacer()

            Button("Çıkış") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .foregroundStyle(.red)
        }
        .padding(.top, 2)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5))
                Spacer()
                Text(valueText)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range)
                .controlSize(.mini)
        }
    }

    private func intSliderRow(
        title: String,
        valueText: String,
        value: Binding<Int>,
        range: ClosedRange<Int>,
        step: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5))
                Spacer()
                Text(valueText)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int($0.rounded()) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound),
                step: Double(step)
            )
            .controlSize(.mini)
        }
    }

    private func bridgeRow(
        title: String,
        installed: Bool,
        onInstall: @escaping () -> Void,
        onUninstall: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Text(installed ? "Kurulu" : "Kurulu Değil")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(installed ? .green : .secondary)
            }
            Spacer()
            if installed {
                Button("Kaldır", role: .destructive, action: onUninstall)
                    .buttonStyle(.glass)
                    .controlSize(.small)
            } else {
                Button("Kur", action: onInstall)
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
            }
        }
    }

    private func quickPathButton(_ title: String, path: String) -> some View {
        Button(title) {
            let url = ProviderHelpers.expandHome(path)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        .font(.system(size: 10, weight: .medium))
        .buttonStyle(.glass)
        .controlSize(.mini)
    }

    private func refreshSavedFlags() {
        var flags: [AgentKind: Bool] = [:]
        for kind in AgentKind.allCases {
            flags[kind] = coordinator.hasAPIKey(for: kind)
        }
        savedFlags = flags
    }
}
