import RunTrackCore
import SwiftUI
import WidgetKit

/// The widget in all its sizes. The app uses it too, for demo screenshots.
struct WeekWidgetView: View {
    static let background = Color(.systemBackground)

    @Environment(\.widgetFamily) private var environmentFamily
    let day: WidgetDay?
    let date: Date
    /// Only for the demo screen, where there is no widget to ask.
    var family: WidgetFamily?

    var body: some View {
        if let day {
            switch family ?? environmentFamily {
            case .systemMedium: WeekMedium(day: day, date: date)
            case .accessoryCircular: WeekCircular(day: day)
            case .accessoryRectangular: WeekRectangular(day: day, date: date)
            case .accessoryInline: WeekInline(day: day)
            default: WeekSmall(day: day, date: date)
            }
        } else {
            Text("Open RunTrack once to fill this widget.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }
}

private struct WeekSmall: View {
    let day: WidgetDay
    let date: Date

    var body: some View {
        VStack(spacing: 10) {
            WeekRing(day: day, size: 92, lineWidth: 10)
            Group {
                if let next = day.next {
                    HStack(spacing: 5) {
                        Image(systemName: next.kind.symbol).foregroundStyle(next.kind.tint)
                        Text(verbatim: "\(next.dayText(from: date)) · \(next.lengthText)")
                    }
                } else if day.hasReachedGoal {
                    Label(day.isPlanDone ? String(localized: "All runs done") : String(localized: "Goal reached"), systemImage: "checkmark.seal.fill").foregroundStyle(Theme.teal)
                } else {
                    Text("\(RunFormat.kilometersShort(day.metersToGo)) km to go")
                }
            }
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct WeekMedium: View {
    let day: WidgetDay
    let date: Date

    var body: some View {
        HStack(spacing: 16) {
            VStack(spacing: 8) {
                WeekRing(day: day, size: 92, lineWidth: 10)
                status
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(width: 100)
            VStack(alignment: .leading, spacing: 0) {
                WeekNextRun(day: day, date: date)
                Spacer(minLength: 6)
                WeekDayBars(day: day)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var status: some View {
        if day.streak > 1 {
            Label("\(day.streak) week streak", systemImage: "flame.fill").foregroundStyle(Theme.flame)
        } else if day.hasReachedGoal {
            Label(day.isPlanDone ? String(localized: "All runs done") : String(localized: "Goal reached"), systemImage: "checkmark.seal.fill").foregroundStyle(Theme.teal)
        } else {
            Text("\(RunFormat.kilometersShort(day.metersToGo)) km to go").foregroundStyle(.secondary)
        }
    }
}

/// The next session of the plan, or the last run for a runner without a plan.
private struct WeekNextRun: View {
    let day: WidgetDay
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let next = day.next {
                HStack(spacing: 4) {
                    Text(verbatim: next.dayText(from: date).uppercased())
                        .foregroundStyle(next.kind.tint)
                    Spacer(minLength: 4)
                    if let days = day.daysToRace {
                        Label("\(days) days", systemImage: "flag.checkered")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption2.weight(.bold))
                Text(verbatim: next.title)
                    .font(.headline)
                    .widgetAccentable()
                Label { Text(verbatim: next.lengthText) } icon: { Image(systemName: next.kind.symbol).foregroundStyle(next.kind.tint) }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let run = day.lastRun {
                Text("Last run")
                    .textCase(.uppercase)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.teal)
                Text(verbatim: "\(RunFormat.kilometers(run.meters)) km")
                    .font(.headline)
                    .widgetAccentable()
                Text(verbatim: "\(RunFormat.pace(run.pace)) /km · \(run.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("Ready for your first run?")
                    .font(.headline)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
}

private struct WeekRing: View {
    let day: WidgetDay
    let size: CGFloat
    let lineWidth: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, day.progress))
                .stroke(Theme.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
            VStack(spacing: -1) {
                Text(verbatim: RunFormat.kilometersShort(day.meters))
                    .font(.system(size: size * 0.27, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("of \(RunFormat.goalKilometers(day.goalKm)) km")
                    .font(.system(size: size * 0.12))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(lineWidth + 2)
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
    }
}

/// Seven small bars, one per day of the week.
private struct WeekDayBars: View {
    let day: WidgetDay

    var body: some View {
        let calendar = Calendar.current
        let symbols = calendar.veryShortWeekdaySymbols
        let longest = max(day.dayMeters.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<7, id: \.self) { index in
                let meters = day.dayMeters[index]
                VStack(spacing: 3) {
                    Capsule()
                        .fill(meters > 0 ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.primary.opacity(0.12)))
                        .frame(width: 8, height: meters > 0 ? 10 + 18 * meters / longest : 8)
                        .widgetAccentable(meters > 0)
                    Text(verbatim: symbols[(calendar.firstWeekday - 1 + index) % 7])
                        .font(.system(size: 10, weight: index == day.todayIndex ? .bold : .regular))
                        .foregroundStyle(index == day.todayIndex ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 42, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

// MARK: Lock screen

private struct WeekCircular: View {
    let day: WidgetDay

    var body: some View {
        Gauge(value: day.progress) {
            Text(verbatim: "km")
        } currentValueLabel: {
            Text(verbatim: RunFormat.kilometersShort(day.meters))
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
    }
}

private struct WeekRectangular: View {
    let day: WidgetDay
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let next = day.next {
                Label { Text(verbatim: "\(next.dayText(from: date)) · \(next.lengthText)") } icon: { Image(systemName: next.kind.symbol) }
                    .font(.headline)
                    .widgetAccentable()
                Text(verbatim: next.title)
            } else {
                Label("This week", systemImage: "figure.run")
                    .font(.headline)
                    .widgetAccentable()
            }
            Gauge(value: day.progress) {
                EmptyView()
            } currentValueLabel: {
                Text("\(RunFormat.kilometersShort(day.meters)) of \(RunFormat.goalKilometers(day.goalKm)) km")
            }
            .gaugeStyle(.accessoryLinearCapacity)
        }
        .font(.caption)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WeekInline: View {
    let day: WidgetDay

    var body: some View {
        Label("\(RunFormat.kilometersShort(day.meters)) of \(RunFormat.goalKilometers(day.goalKm)) km", systemImage: "figure.run")
    }
}

// MARK: Texts

extension WidgetSnapshot.Session {
    /// "Today", "Tomorrow" or the weekday.
    func dayText(from now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Tomorrow")
        case 2...6: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }

    /// "8 km" or "6.5 km".
    var lengthText: String {
        "\(distanceKm.formatted(.number.precision(.fractionLength(0...1)))) km"
    }
}
