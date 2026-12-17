import RunTrackCore
import SwiftUI

/// The card on Home in the first days of a month: "Your November in review".
struct MonthRecapCard: View {
    let recap: MonthRecap
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your \(recap.monthName)").font(.headline)
                    Text("\(String(format: "%.0f", recap.kilometers)) km, \(recap.runs) runs. See your month and your coach's review.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.blue)
            }
            .card()
        }
        .buttonStyle(.plain)
    }
}

/// All monthly reviews, from the Progress tab.
struct MonthReviewList: View {
    @EnvironmentObject private var reviews: MonthReviewStore
    @State private var shown: MonthRecap?

    var body: some View {
        List {
            if reviews.recaps.isEmpty {
                Text("Your first monthly review appears when this month is over.")
                    .foregroundStyle(.secondary)
            }
            ForEach(reviews.recaps) { recap in
                Button {
                    shown = recap
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recap.title).font(.headline)
                            Text("\(String(format: "%.0f", recap.kilometers)) km · \(recap.runs) runs")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "play.circle.fill").foregroundStyle(Theme.blue)
                    }
                }
                .foregroundStyle(.primary)
            }
        }
        .navigationTitle("Monthly reviews")
        .fullScreenCover(item: $shown) { MonthRecapView(recap: $0) }
    }
}

/// "Your previous month" as a short animated story: tap to move on, or let it play.
struct MonthRecapView: View {
    @Environment(\.dismiss) private var dismiss
    let recap: MonthRecap
    @State private var page = 0
    @State private var pageStart = Date()
    @State private var paused = false
    private let pageSeconds = 6.0

    private var pages: [Page] {
        var list: [Page] = [.distance, .days, .weeks, .highlights]
        if !recap.records.isEmpty { list.append(.records) }
        list.append(.coach)
        return list
    }

    enum Page: Hashable { case distance, days, weeks, highlights, records, coach }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: paused)) { timeline in
            let progress = min(1, timeline.date.timeIntervalSince(pageStart) / pageSeconds)
            ZStack(alignment: .top) {
                background
                content(pages[page])
                    .id(page)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(.white)
                bars(progress: progress)
            }
            .onChange(of: progress >= 1) { _, done in
                if done { advance() }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in paused = true }
                .onEnded { value in
                    paused = false
                    if abs(value.translation.height) > 120 { dismiss(); return }
                    if value.location.x < 110 { back() } else { advance() }
                }
        )
        .statusBarHidden()
    }

    private var background: some View {
        LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.8), value: page)
    }

    private var palette: [Color] {
        switch pages[page] {
        case .distance: return [Theme.teal, Theme.blue]
        case .days: return [Theme.blue, Theme.climb]
        case .weeks: return [Theme.climb, Theme.flame]
        case .highlights: return [Theme.flame, Theme.energy]
        case .records: return [Theme.energy, Theme.teal]
        case .coach: return [Color(red: 0.1, green: 0.12, blue: 0.25), Theme.climb]
        }
    }

    private func bars(progress: Double) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(pages.indices, id: \.self) { i in
                    GeometryReader { geo in
                        Capsule().fill(.white.opacity(0.3))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.white)
                                    .frame(width: geo.size.width * (i < page ? 1 : i == page ? progress : 0))
                            }
                    }
                    .frame(height: 3)
                }
            }
            HStack {
                Text(recap.title).font(.subheadline.weight(.semibold))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).padding(8)
                }
                .accessibilityLabel("Close")
            }
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func advance() {
        if page < pages.count - 1 {
            withAnimation(.spring(duration: 0.5)) { page += 1 }
            pageStart = Date()
        } else {
            paused = true
        }
    }

    private func back() {
        withAnimation(.spring(duration: 0.5)) { page = max(0, page - 1) }
        pageStart = Date()
        paused = false
    }

    // MARK: Pages

    @ViewBuilder
    private func content(_ page: Page) -> some View {
        switch page {
        case .distance:
            VStack(spacing: 10) {
                Text("In \(recap.monthName) you ran").font(.title3.weight(.semibold))
                CountingNumber(target: recap.kilometers, decimals: 1)
                    .font(.system(size: 92, weight: .heavy, design: .rounded))
                Text("kilometers").font(.title2.weight(.bold))
                if let change = recap.changePercent {
                    Label(change >= 0 ? String(localized: "\(change) percent more than the month before") : String(localized: "\(-change) percent less than the month before"),
                          systemImage: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.headline)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.18), in: Capsule())
                        .appear(delay: 1.2)
                }
            }
        case .days:
            VStack(spacing: 18) {
                Text("\(recap.runs) runs on \(recap.activeDays) days").font(.title.weight(.bold)).appear(delay: 0)
                DayGrid(days: recap.runDays, count: recap.daysInMonth)
                    .frame(maxWidth: 320)
                HStack(spacing: 24) {
                    big(RunFormat.hoursMinutes(recap.seconds), String(localized: "running"))
                    if recap.longestStreakDays >= 2 { big("\(recap.longestStreakDays)", String(localized: "days in a row")) }
                }
                .appear(delay: 1.6)
                if let weekday = recap.favoriteWeekday {
                    Text("Your favorite running day: \(Self.weekdayName(weekday))")
                        .font(.headline)
                        .appear(delay: 2.2)
                }
            }
        case .weeks:
            VStack(spacing: 18) {
                Text("Week by week").font(.title.weight(.bold))
                WeekBars(weeks: recap.weeklyKm)
                    .frame(height: 220)
                if let done = recap.planDone, let planned = recap.planPlanned {
                    Text("\(done) of \(planned) planned sessions done")
                        .font(.headline)
                        .appear(delay: 1.6)
                }
            }
        case .highlights:
            VStack(spacing: 26) {
                Text("Highlights").font(.title.weight(.bold))
                highlight(icon: "road.lanes", title: String(localized: "Longest run"), value: "\(String(format: "%.1f", locale: Locale.current, recap.longestRunKm)) km", delay: 0.3)
                if let pace = recap.fastestPace, let km = recap.fastestRunKm {
                    highlight(icon: "hare.fill", title: String(localized: "Fastest run"),
                              value: "\(Pace(secondsPerKilometer: pace).formatted) /km · \(String(format: "%.1f", locale: Locale.current, km)) km", delay: 0.9)
                }
                if let climb = recap.climbMeters {
                    highlight(icon: "mountain.2.fill", title: String(localized: "Climbed"), value: "\(Int(climb)) m", delay: 1.5)
                }
                if let hr = recap.averageHeartRate {
                    highlight(icon: "heart.fill", title: String(localized: "Average heart rate"), value: "\(Int(hr)) bpm", delay: 2.1)
                }
            }
        case .records:
            VStack(spacing: 18) {
                Image(systemName: "medal.fill")
                    .font(.system(size: 80))
                    .symbolEffect(.bounce, value: page)
                    .appear(delay: 0)
                Text("New bests").font(.title.weight(.bold))
                ForEach(Array(recap.records.prefix(5).enumerated()), id: \.offset) { i, title in
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.18), in: Capsule())
                        .appear(delay: 0.5 + Double(i) * 0.4)
                }
            }
        case .coach:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("Your coach", systemImage: "sparkles").font(.title2.weight(.bold))
                    Text(recap.coachText ?? MonthReview.offlineText(for: recap))
                        .font(.title3)
                        .fixedSize(horizontal: false, vertical: true)
                        .appear(delay: 0.3)
                    Button { dismiss() } label: {
                        Text("Let's go")
                            .font(.headline)
                            .foregroundStyle(Theme.climb)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .appear(delay: 1)
                }
                .padding(.top, 110)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func big(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 36, weight: .heavy, design: .rounded)).monospacedDigit()
            Text(label).font(.subheadline.weight(.semibold)).opacity(0.85)
        }
    }

    private func highlight(icon: String, title: String, value: String, delay: Double) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .frame(width: 54, height: 54)
                .background(.white.opacity(0.2), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).opacity(0.85)
                Text(value).font(.title2.weight(.heavy)).monospacedDigit()
            }
            Spacer()
        }
        .appear(delay: delay)
    }

    static func weekdayName(_ weekday: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: AppLanguage.current == .german ? "de_DE" : "en_US")
        // Monday = 1 here, Sunday = 1 in the calendar's list.
        return calendar.weekdaySymbols[weekday % 7]
    }
}

/// A number that counts up from zero when it appears.
private struct CountingNumber: View {
    let target: Double
    let decimals: Int
    @State private var value: Double = 0

    var body: some View {
        Color.clear
            .frame(height: 100)
            .modifier(CountingModifier(value: value, decimals: decimals))
            .onAppear {
                withAnimation(.easeOut(duration: 1.6)) { value = target }
            }
    }
}

private struct CountingModifier: AnimatableModifier {
    var value: Double
    let decimals: Int

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    func body(content: Content) -> some View {
        content.overlay {
            Text(String(format: "%.\(decimals)f", locale: Locale.current, value))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}

/// The days of the month, filled in one by one where there was a run.
private struct DayGrid: View {
    let days: [Int]
    let count: Int
    @State private var shown = 0

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
            ForEach(1...max(1, count), id: \.self) { day in
                let ran = days.contains(day)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.white.opacity(ran && day <= shown ? 0.95 : 0.18))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        Text("\(day)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(ran && day <= shown ? Theme.climb : .white.opacity(0.6))
                    }
                    .scaleEffect(ran && day <= shown ? 1 : 0.9)
                    .animation(.spring(duration: 0.35), value: shown)
            }
        }
        .task {
            for day in 1...max(1, count) {
                try? await Task.sleep(for: .milliseconds(35))
                shown = day
            }
        }
    }
}

/// Weekly distance as bars that grow in.
private struct WeekBars: View {
    let weeks: [Double]
    @State private var grown = false

    var body: some View {
        let top = max(weeks.max() ?? 1, 1)
        HStack(alignment: .bottom, spacing: 12) {
            ForEach(Array(weeks.enumerated()), id: \.offset) { i, km in
                VStack(spacing: 6) {
                    Text(String(format: "%.0f", km))
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .opacity(grown ? 1 : 0)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.white)
                        .frame(height: grown ? max(6, 170 * km / top) : 6)
                        .animation(.spring(duration: 0.7).delay(Double(i) * 0.15), value: grown)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { grown = true }
    }
}

private extension View {
    /// Fades and slides the view in after a moment.
    func appear(delay: Double) -> some View { modifier(Appear(delay: delay)) }
}

private struct Appear: ViewModifier {
    let delay: Double
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 16)
            .onAppear {
                withAnimation(.easeOut(duration: 0.5).delay(delay)) { visible = true }
            }
    }
}
