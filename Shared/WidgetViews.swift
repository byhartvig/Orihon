import SwiftUI
import WidgetKit

/// The book being read, and how far.
struct ReadingGlance: View {
    let reading: Glance.Reading?
    let cover: Data?
    let family: WidgetFamily

    var body: some View {
        if let reading {
            switch family {
            case .accessoryCircular:
                Gauge(value: reading.fraction) { EmptyView() } currentValueLabel: { Image(systemName: "book.closed.fill").font(.system(size: 17)) }
                    .gaugeStyle(.accessoryCircularCapacity).widgetAccentable()
                    .accessibilityLabel(reading.title).accessibilityValue(read(reading))
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 6) {
                    Text(reading.title).font(.book(16)).fontWeight(.semibold).lineLimit(2)
                    ProgressView(value: reading.fraction).widgetAccentable().accessibilityValue(read(reading))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                Group { if family == .systemSmall { small(reading) } else { wide(reading) } }
                    .foregroundStyle(Color.ink)
                    .accessibilityElement(children: .ignore).accessibilityLabel("\(reading.title), \(reading.author)").accessibilityValue(read(reading))
            }
        } else if family == .accessoryCircular {
            Image(systemName: "book.closed").font(.system(size: 20)).accessibilityLabel("Pick a book")
        } else {
            Empty(text: "Pick a book", family: family)
        }
    }

    private func small(_ reading: Glance.Reading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 0) {
                picture(reading)
                Spacer(minLength: 0)
                ProgressRing(fraction: reading.fraction, size: 44)
            }
            Text(reading.title).font(.book(15)).lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func wide(_ reading: Glance.Reading) -> some View {
        HStack(alignment: .top, spacing: 16) {
            picture(reading)
            VStack(alignment: .leading, spacing: 4) {
                Text(reading.title).font(.book(19)).lineLimit(2)
                Text(reading.author).font(.app(14)).foregroundStyle(Color.quiet).lineLimit(1)
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 8) {
                    if let page = reading.page, let pages = reading.pages { Text("Page \(page) of \(pages)").font(.app(13)).monospacedDigit().foregroundStyle(Color.quiet) }
                    Spacer(minLength: 0)
                    ProgressRing(fraction: reading.fraction, size: 44)
                }
            }
            .minimumScaleFactor(0.8)
        }
    }

    private func read(_ reading: Glance.Reading) -> String { reading.fraction.formatted(.percent.precision(.fractionLength(0)).locale(.app)) }

    private func picture(_ reading: Glance.Reading) -> some View {
        Color.surface.aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let image = cover.flatMap({ UIImage(data: $0) }) {
                    Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
                } else {
                    Text(reading.title).font(.book(13)).lineLimit(5).minimumScaleFactor(0.7).padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .clipShape(.rect(cornerRadius: 8, style: .continuous))
    }
}

/// Something the reader once underlined, met again.
struct LineGlance: View {
    let line: Glance.Line?
    let family: WidgetFamily

    var body: some View {
        if let line {
            if family == .accessoryRectangular {
                Text(line.text).font(.book(14)).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(line.text).font(.book(family == .systemSmall ? 15 : family == .systemMedium ? 18 : 24)).underline(color: .ribbon)
                        .lineSpacing(family == .systemSmall ? 3 : 6).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    Text(line.title).font(.app(12)).foregroundStyle(Color.quiet).lineLimit(1)
                }
                .foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Empty(text: "Nothing underlined yet", family: family)
        }
    }
}

/// The time that was read this week, and a dot for each day of the last ones. The more was read, the larger the dot, as in the app.
struct DaysGlance: View {
    let glance: Glance
    let date: Date
    let family: WidgetFamily

    var body: some View {
        if glance.days?.values.contains(where: { $0 > 0 }) == true {
            let week = Glance.weeks(1, until: date).first?.compactMap { $0 }.reduce(0) { $0 + glance.seconds(on: $1) } ?? 0
            Group {
                switch family {
                case .accessoryRectangular:
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(Glance.time(week)) this week").font(.book(16)).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
                        HStack(spacing: 4) { ForEach(Array((Glance.weeks(1, until: date).first ?? []).enumerated()), id: \.offset) { dot($1, 16) } }.widgetAccentable()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                case .systemSmall:
                    VStack(alignment: .leading, spacing: 0) {
                        time(week)
                        Spacer(minLength: 6)
                        VStack(spacing: 0) {
                            ForEach(Array(Glance.weeks(4, until: date).enumerated()), id: \.offset) { _, days in
                                HStack(spacing: 0) { ForEach(Array(days.enumerated()), id: \.offset) { dot($1, 17).frame(maxWidth: .infinity) } }
                            }
                        }
                    }
                default:
                    HStack(spacing: 20) {
                        VStack(alignment: .leading, spacing: 0) {
                            time(week)
                            Spacer(minLength: 6)
                            if let streak, streak > 1 { Text("\(streak) days in a row").font(.app(13)).foregroundStyle(Color.quiet).lineLimit(1).minimumScaleFactor(0.8) }
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 0) {
                            ForEach(Array(Glance.weeks(10, until: date).enumerated()), id: \.offset) { _, days in
                                VStack(spacing: 0) { ForEach(Array(days.enumerated()), id: \.offset) { dot($1, 17).frame(maxHeight: .infinity) } }
                            }
                        }
                    }
                }
            }
            .foregroundStyle(family == .accessoryRectangular ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.ink))
            .accessibilityElement(children: .ignore).accessibilityLabel("\(Glance.time(week)) this week")
        } else {
            Empty(text: "Nothing read yet", family: family)
        }
    }

    /// It is over when a whole day has gone by.
    private var streak: Int? {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: date) ?? date
        return glance.seconds(on: date) > 0 || glance.seconds(on: yesterday) > 0 ? glance.streak : nil
    }

    private func time(_ seconds: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Glance.time(seconds)).font(.book(27)).lineLimit(1).minimumScaleFactor(0.6)
            Text("this week").font(.app(13)).foregroundStyle(Color.quiet)
        }
    }

    @ViewBuilder private func dot(_ day: Date?, _ cell: CGFloat) -> some View {
        let seconds = day.map { glance.seconds(on: $0) } ?? 0, isToday = day.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
        let full = seconds > 0 ? 0.3 + 0.6 * min(1, Double(seconds) / 3600).squareRoot() : isToday ? 0.4 : 0.18
        Circle().fill(isToday ? AnyShapeStyle(Color.ribbon) : seconds > 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.25)))
            .frame(width: cell * full, height: cell * full).widgetAccentable(isToday).opacity(day == nil ? 0 : 1)
            .frame(width: cell, height: cell)
    }
}

private struct Empty: View {
    let text: LocalizedStringKey
    let family: WidgetFamily

    var body: some View {
        Text(text).font(.book(family == .accessoryRectangular ? 14 : 17)).foregroundStyle(family == .accessoryRectangular ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.quiet))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
