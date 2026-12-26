import Charts
import SwiftUI

/// The books that have been read, folded as an orihon, and what was read in a year: the time, a dot for each day, and the books.
struct ReadingView: View {
    @Environment(Library.self) private var library
    @State private var year: ReadingYear?
    @State private var chosen: Int?
    @State private var problem: LocalizedStringResource?
    /// The day that was pressed, written as the server writes it.
    @State private var day: String?
    @State private var path: [Step] = []
    @Namespace private var covers
    @State private var roll = Roll()
    @State private var showsDays = false
    let read: (Book) -> Void

    var body: some View {
        // There are days only where the time is counted, and before the first book is finished there is nothing else.
        let finished = library.finished, isDays = library.countsReading && (showsDays || finished.isEmpty)
        NavigationStack(path: $path) {
            Group { if isDays { days } else { Strip(books: finished) { path.append(.book($0, from: nil)) } } }
            .toolbar {
                if library.countsReading, !finished.isEmpty {
                    ToolbarItem(placement: .principal) {
                        Picker("Show", selection: $showsDays.animation(.smooth)) {
                            Text("Finished").tag(false)
                            Text("Days").tag(true)
                        }
                        .pickerStyle(.segmented).frame(width: 180)
                    }
                }
            }
            .navigationTitle("Your reading").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .book(let id, _): BookPage(id: id, open: { path.append(.book($0, from: nil)) }, read: read) { path.append(.topic($0)) }
                case .topic(let topic): TopicPage(topic: topic, shown: nil, covers: covers) { path.append(.book($0, from: nil)) }
                case .folder: EmptyView()
                }
            }
        }
        .task(id: chosen) { if library.countsReading { await fetch() } }
        .onChange(of: library.countsReading) { if library.countsReading { Task { await fetch() } } }
    }

    private var days: some View {
        List {
            if let year {
                Group {
                    if year.books.isEmpty { Text("Nothing read yet").foregroundStyle(Color.quiet) } else {
                        summary(year).padding(.bottom, 8)
                        YearChart(year: year, day: $day).padding(.bottom, 24)
                        ForEach(year.books) { read in row(read) }
                    }
                }
                .listRowSeparator(.hidden).listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 6, leading: 24, bottom: 6, trailing: 24))
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).frame(maxWidth: 720).frame(maxWidth: .infinity)
        .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentOffset.y + $0.contentInsets.top).rounded() } action: { roll.way = min(420, $1) }
        .background(alignment: .top) {
            // In the colours of the book that was read the most, and rolled away with the page.
            if let most { RollingGlow(book: most, roll: roll) }
        }
        .background(Color.page)
        .overlay { if year == nil { if let problem { Text(problem).foregroundStyle(Color.quiet) } else { ProgressView() } } }
        .toolbar {
            if let year, year.years.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu(String(year.year)) {
                        Picker("Year", selection: Binding { year.year } set: { chosen = $0 }) { ForEach(year.years, id: \.self) { Text(String($0)) } }
                    }
                }
            }
        }
    }

    private var most: Book? { year?.books.max { $0.seconds < $1.seconds }.flatMap { library.book($0.id) }.flatMap { $0.hasCover ? $0 : nil } }

    private func fetch() async {
        // What was shown the last time is there at once.
        if year == nil { year = library.lastYear }
        do {
            let found = try await library.reading(in: chosen)
            withAnimation(.smooth) { (year, day) = (found, nil) }
        } catch is CancellationError {
        } catch {
            problem = library.reason(error)
        }
    }

    private func summary(_ year: ReadingYear) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.time(day.map { year.days[$0] ?? 0 } ?? year.seconds)).font(.book(52, .largeTitle)).contentTransition(.numericText()).minimumScaleFactor(0.6).lineLimit(1)
            Text(day.flatMap(Self.date) ?? Self.words(year)).foregroundStyle(Color.ink.opacity(0.75)).contentTransition(.opacity)
        }
        .animation(.smooth(duration: 0.3), value: day)
        .accessibilityElement(children: .combine)
    }

    private func row(_ read: ReadingYear.Read) -> some View {
        let book = library.book(read.id)
        return Button { path.append(.book(read.id, from: nil)) } label: {
            HStack(spacing: 16) {
                Cover(book: book ?? Book(id: read.id, title: read.title, author: read.author, genres: [], format: "", size: 0, addedAt: 0, updatedAt: 0, hasCover: false)).frame(width: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(read.title).font(.book(17)).lineLimit(2)
                    Text(read.author).font(.app(14, .subheadline)).foregroundStyle(Color.quiet).lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    if read.finishedAt != nil { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).accessibilityLabel("Finished") }
                    if read.seconds > 0 { Text(Self.time(read.seconds)).monospacedDigit() }
                }
                .font(.app(14, .subheadline)).foregroundStyle(Color.quiet)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(book == nil)
    }

    static func time(_ seconds: Int) -> String {
        Glance.time(seconds)
    }

    private static func date(_ day: String) -> String? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return date.formatted(.dateTime.day().month(.wide).locale(.app))
    }

    private static func words(_ year: ReadingYear) -> String {
        switch year.finished {
        case 0: year.days.count == 1 ? String(localized: "1 day") : String(localized: "\(year.days.count) days")
        case 1: String(localized: "1 book finished")
        default: String(localized: "\(year.finished) books finished")
        }
    }
}

/// How far the page is rolled. Kept by itself, so only the light moves with it and the year isn't drawn again and again.
@Observable private final class Roll { var way: CGFloat = 0 }

private struct RollingGlow: View {
    let book: Book
    let roll: Roll
    var body: some View {
        VStack(spacing: 0) {
            CoverGlow(book: book, height: 420).offset(y: -roll.way)
            Spacer(minLength: 0)
        }
        .ignoresSafeArea()
    }
}

/// The months below each other, with a dot for each day. The more was read, the larger the dot; an hour fills it.
private struct YearChart: View {
    let year: ReadingYear
    @Binding var day: String?
    @State private var width: CGFloat = 0

    private struct Dot: Identifiable { let id: String; let day: Int; let month: String; let seconds: Int; let isToday: Bool }
    private static let months: [String] = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .app
        return calendar.shortMonthSymbols
    }()

    private var dots: [Dot] {
        let calendar = Calendar(identifier: .gregorian)
        return (1...12).flatMap { month in
            let first = calendar.date(from: DateComponents(year: year.year, month: month, day: 1)) ?? .now
            return (calendar.range(of: .day, in: .month, for: first) ?? 1..<31).map { day in
                let id = Self.id(year.year, month, day)
                return Dot(id: id, day: day, month: Self.months[month - 1], seconds: year.days[id] ?? 0, isToday: id == year.today)
            }
        }
    }

    private static func id(_ year: Int, _ month: Int, _ day: Int) -> String { "\(year)-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)" }

    var body: some View {
        let cell = min(20, max(6, width / 31))
        HStack(spacing: 8) {
            // Charts would lay the names on top of the first days.
            VStack(spacing: 0) {
                ForEach(Self.months, id: \.self) { Text(verbatim: $0).lineLimit(1).fixedSize().frame(maxHeight: .infinity) }
            }
            .font(.app(12, .caption)).dynamicTypeSize(...DynamicTypeSize.large).foregroundStyle(Color.quiet).accessibilityHidden(true)
            chart(cell).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .frame(height: max(1, max(cell, 15) * 12))
        .sensoryFeedback(.selection, trigger: day)
    }

    private func chart(_ cell: CGFloat) -> some View {
        Chart(dots) { dot in
            PointMark(x: .value("Day", dot.day), y: .value("Month", dot.month))
                .symbolSize(size(dot, in: cell))
                .foregroundStyle(dot.isToday && dot.seconds > 0 ? Color.ribbon : dot.seconds > 0 ? Color.ink : Color.quiet.opacity(0.35))
                .accessibilityLabel(Text(verbatim: "\(dot.month) \(dot.day)")).accessibilityValue(ReadingView.time(dot.seconds)).accessibilityHidden(dot.seconds == 0)
        }
        .chartXScale(domain: 0.5...31.5)
        .chartYScale(domain: Self.months)
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
        .chartGesture { chart in
            SpatialTapGesture().onEnded { tap in
                guard let x = chart.value(atX: tap.location.x, as: Double.self), let name = chart.value(atY: tap.location.y, as: String.self), let month = Self.months.firstIndex(of: name) else { return day = nil }
                let pressed = Self.id(year.year, month + 1, min(31, max(1, Int(x.rounded()))))
                day = pressed == day || year.days[pressed] == nil ? nil : pressed
            }
        }
    }

    /// Charts measures its symbols by area.
    private func size(_ dot: Dot, in cell: CGFloat) -> CGFloat {
        let full = dot.seconds > 0 ? 0.3 + 0.6 * min(1, Double(dot.seconds) / 3600).squareRoot() : 0.18
        let across = cell * full * (dot.id == day ? 1.4 : 1)
        return across * across * .pi / 4
    }
}
