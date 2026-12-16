import AgentNotchCore
import SwiftUI

struct AnalyticsView: View {
    @Bindable var coordinator: UsageCoordinator
    var privacyMode: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow

            if coordinator.isScanningAnalytics && coordinator.analytics == nil {
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Yerel oturum logları taranıyor...")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else if let summary = coordinator.analytics {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        kpiRow(summary: summary)
                        weeklyBarChart(days: summary.days)
                        topModelsCard(models: summary.topModels, totalWeek: summary.weekTokens)

                        Text("Son 7 gün · \(summary.scannedFilesCount) yerel oturum logu · maliyet tahminidir")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary.opacity(0.85))
                            .padding(.horizontal, 4)
                    }
                    .padding(.bottom, 4)
                }
                .scrollIndicators(.hidden)
            } else {
                emptyState
            }
        }
        .onAppear {
            Task {
                await coordinator.refreshAnalytics()
            }
        }
    }

    private var headerRow: some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.blue)
                Text("Kullanım & Maliyet (7 Gün)")
                    .font(.system(size: 12.5, weight: .semibold))
            }
            Spacer()
            if coordinator.isScanningAnalytics {
                ProgressView()
                    .controlSize(.mini)
            }
        }
    }

    private func kpiRow(summary: UsageAnalyticsSummary) -> some View {
        HStack(spacing: 8) {
            kpiTile(
                title: "Bugün",
                value: TurkishFormatters.formatTokenCount(summary.todayTokens),
                sub: String(format: "~$%.2f", summary.estimatedTodayCostUSD),
                tint: .blue
            )
            kpiTile(
                title: "7 Gün Toplam",
                value: TurkishFormatters.formatTokenCount(summary.weekTokens),
                sub: "token",
                tint: .purple
            )
            kpiTile(
                title: "Haftalık Tahmin",
                value: String(format: "$%.2f", summary.estimatedWeekCostUSD),
                sub: "yerel hesap",
                tint: .green
            )
        }
    }

    private func kpiTile(title: String, value: String, sub: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(sub)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(tint.opacity(0.9))
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(tint.opacity(0.10)), in: .rect(cornerRadius: 13))
    }

    private func weeklyBarChart(days: [DailyTokenBucket]) -> some View {
        let maxTokens = max(1, days.map(\.totalTokens).max() ?? 1)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Günlük Token Dağılımı")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Maks: \(TurkishFormatters.formatTokenCount(maxTokens))")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(days) { day in
                    let ratio = CGFloat(day.totalTokens) / CGFloat(maxTokens)
                    let barHeight = day.totalTokens > 0 ? max(6, ratio * 74) : 3

                    VStack(spacing: 4) {
                        Text(day.totalTokens > 0 ? TurkishFormatters.formatTokenCount(day.totalTokens) : "")
                            .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(day.isToday ? .primary : .secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(height: 11)

                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(barFill(for: day))
                            .frame(height: barHeight)
                            .shadow(
                                color: day.isToday ? Color.blue.opacity(0.45) : .clear,
                                radius: 5
                            )

                        Text(day.dayLabel)
                            .font(.system(size: 9.5, weight: day.isToday ? .bold : .medium))
                            .foregroundStyle(day.isToday ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(day.id): \(TurkishFormatters.formatTokenCount(day.totalTokens)) token (\(String(format: "~$%.2f", day.estimatedCostUSD)))")
                }
            }
            .frame(height: 108, alignment: .bottom)
        }
        .padding(11)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private func barFill(for day: DailyTokenBucket) -> LinearGradient {
        if day.totalTokens == 0 {
            return LinearGradient(
                colors: [Color.white.opacity(0.10), Color.white.opacity(0.06)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        if day.isToday {
            return LinearGradient(
                colors: [Color(red: 0.25, green: 0.72, blue: 1.0), Color(red: 0.45, green: 0.44, blue: 1.0)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        let dominantAgent = day.byAgent.max(by: { $0.value < $1.value })?.key ?? .gemini
        let accent = dominantAgent.accentColor
        return LinearGradient(
            colors: [accent.opacity(0.90), accent.opacity(0.45)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func topModelsCard(models: [ModelUsageSummary], totalWeek: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("En Çok Kullanılan Modeller")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)

            if models.isEmpty {
                Text("Son 7 günde kayıtlı model kullanımı bulunamadı.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                let denom = max(1, totalWeek)
                ForEach(models) { item in
                    let pct = Double(item.tokens) / Double(denom)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(item.agent.accentColor)
                                .frame(width: 6, height: 6)
                            Text(privacyMode ? item.agent.shortName : item.model)
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(TurkishFormatters.formatTokenCount(item.tokens))
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text(String(format: "~$%.2f", item.estimatedCostUSD))
                                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule()
                                    .fill(item.agent.accentColor.opacity(0.85))
                                    .frame(width: max(6, geo.size.width * CGFloat(pct)))
                            }
                        }
                        .frame(height: 4)
                    }
                }
            }
        }
        .padding(11)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.bar")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
            Text("Henüz yerel kullanım verisi yok")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }
}
