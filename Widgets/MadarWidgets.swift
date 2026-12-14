import SwiftUI
import WidgetKit

// MARK: timeline (reads the snapshot the app saved; no network here)

struct MadarEntry: TimelineEntry {
    let date: Date
    let snapshot: MadarSnapshot?
}

struct MadarProvider: TimelineProvider {
    func placeholder(in context: Context) -> MadarEntry { MadarEntry(date: Date(), snapshot: .placeholder) }

    func getSnapshot(in context: Context, completion: @escaping (MadarEntry) -> Void) {
        completion(MadarEntry(date: Date(), snapshot: context.isPreview ? .placeholder : MadarSnapshot.load() ?? .placeholder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MadarEntry>) -> Void) {
        let entry = MadarEntry(date: Date(), snapshot: MadarSnapshot.load())
        // The app reloads the widgets after each sync; this is only a safety refresh.
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(30 * 60))))
    }
}

// MARK: pieces

private struct Badge: View {
    let code: String
    let color: String
    var body: some View {
        if !code.isEmpty {
            Text(code)
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Color(madarHex: color).opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(Color(madarHex: color))
        }
    }
}

private struct Ring: View {
    let progress: Double
    var lineWidth: CGFloat = 7
    var body: some View {
        ZStack {
            Circle().stroke(Color.madarGreen.opacity(0.15), lineWidth: lineWidth)
            Circle().trim(from: 0, to: progress)
                .stroke(Color.madarGreen, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

private struct EmptyHint: View {
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "arrow.clockwise.circle").font(.title3)
            Text("افتح مدار مرة").font(.caption2)
        }
        .foregroundStyle(.secondary)
    }
}

// MARK: «الآن» — small, medium, lock screen

struct NowView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MadarEntry

    var body: some View {
        if let s = entry.snapshot {
            switch family {
            case .accessoryInline:
                Text(s.now.map { "◎ \($0.title)" } ?? "مدار · \(s.points)/\(s.target)")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Text("الآن").font(.caption2.bold())
                    Text(s.now?.title ?? "ما فيه مهمة الآن").font(.caption).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("الآن").font(.caption.bold()).foregroundStyle(Color.madarGreen)
                        Spacer()
                        if let n = s.now { Badge(code: n.code, color: n.color) }
                    }
                    Text(s.now?.title ?? "ما فيه مهمة الآن")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(family == .systemSmall ? 4 : 2)
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        if let t = s.now?.time, !t.isEmpty { Label(t, systemImage: "clock").font(.caption2) }
                        Spacer()
                        Text("\(s.points)/\(s.target)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .widgetURL(URL(string: s.now.map { "madar://task/\($0.id)" } ?? "madar://today"))
            }
        } else {
            EmptyHint()
        }
    }
}

struct NowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MadarNow", provider: MadarProvider()) { entry in
            NowView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("الآن")
        .description("المهمة اللي تهمك الحين.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: «اليوم» — medium: الآن + أهم 3 + الحلقة

struct TodayView: View {
    let entry: MadarEntry

    var body: some View {
        if let s = entry.snapshot {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    if let n = s.now {
                        Link(destination: URL(string: "madar://task/\(n.id)")!) {
                            row(n, emphasized: true)
                        }
                    }
                    ForEach(s.top3.prefix(s.now == nil ? 3 : 2)) { item in
                        Link(destination: URL(string: "madar://task/\(item.id)")!) { row(item, emphasized: false) }
                    }
                    if s.now == nil && s.top3.isEmpty {
                        Text("يومك صافي ✓").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                VStack(spacing: 6) {
                    ZStack {
                        Ring(progress: s.progress)
                        VStack(spacing: 0) {
                            Text("\(s.points)").font(.system(size: 15, weight: .bold).monospacedDigit())
                            Text("/\(s.target)").font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 58, height: 58)
                    HStack(spacing: 2) {
                        Image(systemName: "flame.fill").foregroundStyle(.orange)
                        Text("\(s.streak)").monospacedDigit()
                    }
                    .font(.caption2)
                    if let r = s.recovery {
                        Text("\(r)%").font(.caption2.monospacedDigit()).foregroundStyle(r < 34 ? .red : r < 67 ? .orange : .green)
                    }
                }
            }
            .widgetURL(URL(string: "madar://today"))
        } else {
            EmptyHint()
        }
    }

    private func row(_ item: MadarSnapshot.Item, emphasized: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: emphasized ? "scope" : "star.fill")
                .font(.system(size: 9))
                .foregroundStyle(emphasized ? Color.madarGreen : .orange)
            Text(item.title)
                .font(emphasized ? .caption.weight(.semibold) : .caption)
                .lineLimit(1)
            Spacer(minLength: 2)
            Badge(code: item.code, color: item.color)
        }
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MadarToday", provider: MadarProvider()) { entry in
            TodayView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("يومي")
        .description("الآن وأهم 3 ونقاط اليوم والسلسلة.")
        .supportedFamilies([.systemMedium])
    }
}

// MARK: النقاط — small ring + lock-screen circle

struct PointsView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MadarEntry

    var body: some View {
        if let s = entry.snapshot {
            if family == .accessoryCircular {
                Gauge(value: s.progress) { Text("مدار") } currentValueLabel: { Text("\(s.points)").monospacedDigit() }
                    .gaugeStyle(.accessoryCircularCapacity)
            } else {
                VStack(spacing: 8) {
                    ZStack {
                        Ring(progress: s.progress, lineWidth: 9)
                        VStack(spacing: 0) {
                            Text("\(s.points)").font(.system(size: 24, weight: .bold).monospacedDigit())
                            Text("من \(s.target)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 92, height: 92)
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill").foregroundStyle(.orange)
                        Text("\(s.streak) يوم").monospacedDigit()
                    }
                    .font(.caption)
                }
                .widgetURL(URL(string: "madar://today"))
            }
        } else {
            EmptyHint()
        }
    }
}

struct PointsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MadarPoints", provider: MadarProvider()) { entry in
            PointsView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("نقاط اليوم")
        .description("تقدمك نحو هدف اليوم والسلسلة.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

// MARK: إضافة سريعة

struct QuickAddWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MadarQuickAdd", provider: MadarProvider()) { _ in
            ZStack {
                Image(systemName: "plus")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color.madarGreen)
            }
            .widgetURL(URL(string: "madar://quick-add"))
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("مهمة جديدة")
        .description("ضغطة وتضيف مهمة.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

@main
struct MadarWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NowWidget()
        TodayWidget()
        PointsWidget()
        QuickAddWidget()
        MadarFocusLiveActivity()
    }
}
