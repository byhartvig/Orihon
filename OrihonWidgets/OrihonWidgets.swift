import AppIntents
import SwiftUI
import WidgetKit

@main
struct OrihonWidgets: WidgetBundle {
    var body: some Widget {
        ReadingWidget()
        DaysWidget()
        LineWidget()
        ReadingControl()
    }
}

/// A button for Control Centre, the Lock Screen and the Action button.
struct ReadingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "continue") {
            ControlWidgetButton(action: OpenCurrentBook()) { Label("Continue reading", systemImage: "book") }
        }
        .displayName("Continue reading").description("Opens your book at the page you left.")
    }
}

struct Moment: TimelineEntry {
    let date: Date
    var glance = Glance()
    var cover: Data?
    var line: Glance.Line? { Glance.line(of: glance.lines, on: date) { $0.madeAt } }
}

/// The app says when there is something new to show. By themselves the widgets only turn to the next line at midnight.
struct Moments: TimelineProvider {
    func placeholder(in context: Context) -> Moment { Self.example }

    func getSnapshot(in context: Context, completion: @escaping (Moment) -> Void) {
        var moment = Self.now()
        if context.isPreview {
            if moment.glance.reading == nil { (moment.glance.reading, moment.cover) = (Self.example.glance.reading, nil) }
            if moment.glance.days == nil { (moment.glance.days, moment.glance.streak) = (Self.example.glance.days, Self.example.glance.streak) }
            if moment.line == nil { moment.glance.lines = Self.example.glance.lines }
        }
        completion(moment)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Moment>) -> Void) {
        let now = Self.now(), calendar = Calendar.current, today = calendar.startOfDay(for: now.date)
        let days = (1...7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }.map { Moment(date: $0, glance: now.glance, cover: now.cover) }
        completion(Timeline(entries: [now] + days, policy: .atEnd))
    }

    private static func now() -> Moment { Moment(date: .now, glance: .read(), cover: Glance.cover()) }

    /// Shown where widgets are chosen, before there is anything of one's own.
    private static let example = Moment(date: .now, glance: Glance(
        reading: .init(id: "", title: "Alice’s Adventures in Wonderland", author: "Lewis Carroll", fraction: 0.38, pages: 116, updatedAt: 0),
        lines: [.init(id: "", text: "It’s no use going back to yesterday, because I was a different person then.", book: "", title: "Alice’s Adventures in Wonderland", madeAt: 0)],
        days: Dictionary(uniqueKeysWithValues: (0..<70).map { (Glance.day(.now - Double($0) * 86400), [1500, 2700, 900, 0, 3600, 1800, 2100, 0, 1200, 3000, 600][$0 % 11]) }), streak: 3
    ))
}

struct ReadingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "reading", provider: Moments()) { ReadingEntry(moment: $0) }
            .configurationDisplayName("Your book").description("How far you are in it. Press it to read on.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct DaysWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "days", provider: Moments()) { DaysEntry(moment: $0) }
            .configurationDisplayName("Your reading").description("How long you have read, day by day.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct LineWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "line", provider: Moments()) { LineEntry(moment: $0) }
            .configurationDisplayName("Line of the day").description("Something you once underlined, another each day.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

private struct ReadingEntry: View {
    @Environment(\.widgetFamily) private var family
    let moment: Moment

    var body: some View {
        ReadingGlance(reading: moment.glance.reading, cover: moment.cover, family: family)
            .widgetURL(moment.glance.reading.flatMap { Glance.link(book: $0.id) })
            .containerBackground(Color.page, for: .widget)
    }
}

private struct DaysEntry: View {
    @Environment(\.widgetFamily) private var family
    let moment: Moment

    var body: some View {
        DaysGlance(glance: moment.glance, date: moment.date, family: family)
            .widgetURL(Glance.days)
            .containerBackground(Color.page, for: .widget)
    }
}

private struct LineEntry: View {
    @Environment(\.widgetFamily) private var family
    let moment: Moment

    var body: some View {
        LineGlance(line: moment.line, family: family)
            .widgetURL(moment.line.flatMap { Glance.link(book: $0.book, line: $0.id) })
            .containerBackground(Color.page, for: .widget)
    }
}
