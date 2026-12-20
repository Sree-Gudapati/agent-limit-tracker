import Charts
import GaugeCore
import SwiftUI

struct TokenUsageView: View {
    let refresh: Int
    let now: Date
    let discovery: AgentDiscovery
    @State private var history: TokenHistory?
    @State private var loading = true

    private struct Request: Equatable {
        let refresh: Int
        let interval: Int
    }

    var body: some View {
        VStack {
            if let history {
                TokenChart(history: history)
            } else {
                ProgressView("Reading local activity…").frame(maxWidth: .infinity, minHeight: 220)
            }
        }
        .overlay(alignment: .topTrailing) {
            if loading && history != nil { ProgressView().controlSize(.small) }
        }
        .task(id: Request(refresh: refresh, interval: Int(now.timeIntervalSince1970 / 300))) {
            loading = true
            let scan = Task.detached(priority: .utility) { [discovery] in TokenHistory.load(discovery: discovery) }
            let result = await withTaskCancellationHandler {
                await scan.value
            } onCancel: { scan.cancel() }
            guard !Task.isCancelled else { return }
            history = result
            loading = false
        }
    }
}

/// Local token activity, grouped by the harness that ran it or the provider that served it.
/// This is not plan usage: provider quotas live on the Limits tab.
struct TokenChart: View {
    let history: TokenHistory
    @AppStorage("activityGroupsByProvider") private var byProvider = false
    @AppStorage("activityIncludesCache") private var includeCache = false
    @State private var filter: String?
    @State private var selectedDay: Date?

    private var groups: [String] { byProvider ? history.providers : history.harnesses.sorted() }
    private var dayIndex: Int? { selectedDay.flatMap(history.days.firstIndex(of:)) }

    private func name(_ id: String) -> String {
        byProvider ? ActivityProvider.displayName(for: id) : ProviderDisplay.displayName(for: id)
    }

    private func breakdowns(_ id: String?) -> [TokenBreakdown] {
        byProvider ? history.breakdowns(provider: id) : history.breakdowns(harness: id)
    }

    private func values(_ id: String?) -> [Int] { breakdowns(id).map { $0.count(includingCache: includeCache) } }

    private func total(_ id: String?) -> Int {
        let values = values(id)
        return dayIndex.map { values[$0] } ?? values.reduce(0, +)
    }

    private func selected(_ id: String?) -> TokenBreakdown {
        let values = breakdowns(id)
        return dayIndex.map { values[$0] } ?? values.reduce(TokenBreakdown(), +)
    }

    private func style(_ id: String) -> AnyShapeStyle {
        switch id {
        case "claude", "anthropic": AnyShapeStyle(Theme.claude)
        case "codex", "openai": AnyShapeStyle(Theme.codex)
        case "antigravity", "google": AnyShapeStyle(LinearGradient(colors: Theme.antigravityStops,
                                                                    startPoint: .leading, endPoint: .trailing))
        case "opencode": AnyShapeStyle(Color.indigo)
        case ActivityProvider.unknown: AnyShapeStyle(Color.gray)
        default: AnyShapeStyle(Monogram.color(for: name(id)))
        }
    }

    private static func short(_ value: Int) -> String { value.formatted(.number.notation(.compactName)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(values(filter).contains(where: { $0 > 0 }) ? total(filter).formatted() : "—")
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text("\(includeCache ? "Tokens" : "Tokens excl. cache") · \(filter.map(name) ?? (byProvider ? "All providers" : "All harnesses"))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 4) {
                    Picker("Group by", selection: $byProvider) {
                        Text("Harness").tag(false)
                        Text("Provider").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).controlSize(.mini).fixedSize()
                    if let selectedDay {
                        Button("\(selectedDay.formatted(.dateTime.month(.abbreviated).day())) ×") {
                            self.selectedDay = nil
                        }.controlSize(.mini)
                    } else {
                        Text("Last 7 days").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if values(filter).contains(where: { $0 > 0 }) {
                chart.frame(height: 124)
                kinds
            } else {
                Text(includeCache ? "No local token records in the last 7 days." : "No tokens outside cache in the last 7 days.")
                    .font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 124)
            }

            Divider()
            ForEach(groups, id: \.self) { id in
                Button {
                    filter = filter == id ? nil : id
                } label: {
                    HStack {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(style(id)).frame(width: 14, height: 10)
                        Text(name(id)).lineLimit(1)
                        if filter == id { Image(systemName: "checkmark") }
                        Spacer()
                        Text(values(id).contains(where: { $0 > 0 }) ? total(id).formatted() : "No local data")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.callout)
                .accessibilityAddTraits(filter == id ? .isSelected : [])
            }
            if let filter { models(for: filter) }

            HStack {
                Toggle("Include cache", isOn: $includeCache)
                    .toggleStyle(.checkbox).controlSize(.small)
                    .help("Cached context is re-read on every turn, so it dwarfs new tokens and is usually billed differently.")
                Spacer()
                if filter != nil || selectedDay != nil {
                    Button("Show all") { filter = nil; selectedDay = nil }
                        .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                } else {
                    Text("Click a row or bar to filter")
                }
            }.font(.caption).foregroundStyle(.secondary)
            Text("Local activity on this Mac, not plan usage. Plan limits are on the Limits tab.")
                .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            if !history.incomplete.isEmpty {
                Text("Incomplete data: " + history.incomplete.sorted().map(ProviderDisplay.displayName).joined(separator: ", "))
                    .font(.caption).foregroundStyle(Theme.warning)
            }
        }
        .onChange(of: history.days) { selectedDay = nil }
        .onChange(of: byProvider) { filter = nil }
    }

    /// Input, output, reasoning and cache for the current selection.
    private var kinds: some View {
        let b = selected(filter)
        let parts = [("In", b.input), ("Out", b.output), ("Reasoning", b.reasoning),
                     ("Other", b.unclassified), ("Cache", includeCache ? b.cacheRead + b.cacheWrite : 0)]
            .filter { $0.1 > 0 }
        return Text(parts.map { "\($0.0) \(Self.short($0.1))" }.joined(separator: " · "))
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityLabel(parts.map { "\($0.0) \($0.1) tokens" }.joined(separator: ", "))
    }

    /// The three busiest models behind the selected harness or provider.
    @ViewBuilder
    private func models(for id: String) -> some View {
        let models = byProvider
            ? history.models(provider: id, day: dayIndex, includingCache: includeCache)
            : history.models(harness: id, day: dayIndex, includingCache: includeCache)
        if !models.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(models.prefix(3), id: \.name) { model in
                    HStack {
                        Text(model.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Self.short(model.count)).monospacedDigit()
                    }
                }
                if models.count > 3 {
                    Text("+\(models.count - 3) more models")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.leading, 22)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(history.days.indices, id: \.self) { index in
                let day = history.days[index]
                ForEach(groups.filter { filter == nil || filter == $0 }, id: \.self) { id in
                    let count = values(id)[index]
                    BarMark(x: .value("Day", day, unit: .day), y: .value("Tokens", count), width: .ratio(0.68))
                        .foregroundStyle(style(id))
                        .opacity(selectedDay == nil || selectedDay == day ? 1 : 0.35)
                        .accessibilityLabel("\(name(id)), \(day.formatted(date: .abbreviated, time: .omitted))")
                        .accessibilityValue("\(count) tokens")
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) {
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel(format: Decimal.FormatStyle.number.notation(.compactName))
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { point in
                        guard let frame = proxy.plotFrame, geo[frame].contains(point),
                              let date: Date = proxy.value(atX: point.x - geo[frame].minX) else { return }
                        let day = Calendar.current.startOfDay(for: date)
                        selectedDay = day == selectedDay ? nil : day
                    }
            }
        }
    }
}
