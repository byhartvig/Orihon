import SwiftUI
import WidgetKit

/// The book being read, with its thread beside it.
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
                HStack(alignment: .top, spacing: 16) {
                    picture(reading)
                    if family != .systemSmall {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(reading.title).font(.book(19)).lineLimit(3)
                            Text(reading.author).font(.app(14)).foregroundStyle(Color.quiet).lineLimit(1)
                            Spacer(minLength: 0)
                            if let page = reading.page, let pages = reading.pages { Text("Page \(page) of \(pages)").font(.app(13)).monospacedDigit().foregroundStyle(Color.quiet) }
                        }
                        .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                    BookProgress(fraction: reading.fraction, starts: reading.starts ?? []).widgetAccentable().frame(width: 14)
                        .background(HierarchicalShapeStyle.primary.opacity(0.06), in: .capsule)
                }
                .foregroundStyle(Color.ink)
                .accessibilityElement(children: .ignore).accessibilityLabel("\(reading.title), \(reading.author)").accessibilityValue(read(reading))
            }
        } else if family == .accessoryCircular {
            Image(systemName: "book.closed").font(.system(size: 20)).accessibilityLabel("Pick a book")
        } else {
            Empty(text: "Pick a book", family: family)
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

private struct Empty: View {
    let text: LocalizedStringKey
    let family: WidgetFamily

    var body: some View {
        Text(text).font(.book(family == .accessoryRectangular ? 14 : 17)).foregroundStyle(family == .accessoryRectangular ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.quiet))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
