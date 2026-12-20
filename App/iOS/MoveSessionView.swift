import RunTrackCore
import SwiftUI

/// Moves a planned run to another day, optionally pushing the next runs back so rest days
/// stay where they are needed, or takes it out of the plan. Shows every change before saving.
struct MoveSessionView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: PlanStore
    @EnvironmentObject private var health: HealthService
    let session: PlannedSession
    let range: ClosedRange<Date>
    /// Called after the run was skipped, so the screen behind can close too.
    var onSkip: () -> Void = {}

    @State private var day: Date
    @State private var shift = true
    @State private var confirmSkip = false

    init(session: PlannedSession, range: ClosedRange<Date>, onSkip: @escaping () -> Void = {}) {
        self.session = session
        self.range = range
        self.onSkip = onSkip
        let calendar = Calendar.current
        let own = calendar.startOfDay(for: session.date)
        let next = calendar.date(byAdding: .day, value: 1, to: max(own, range.lowerBound)) ?? own
        _day = State(initialValue: min(max(next, range.lowerBound), range.upperBound))
    }

    private var moves: [SessionMove] {
        store.previewMove(session, to: day, shiftFollowing: shift, runs: health.runs)
    }

    /// The next two weeks of days to pick from.
    private var quickDays: [Date] {
        let calendar = Calendar.current
        return (0..<14).compactMap { calendar.date(byAdding: .day, value: $0, to: range.lowerBound) }.filter { $0 <= range.upperBound }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickDays, id: \.self) { option in
                                    DayChip(date: option,
                                            selected: Calendar.current.isDate(option, inSameDayAs: day),
                                            isOwnDay: Calendar.current.isDate(option, inSameDayAs: session.date),
                                            hasRun: !(store.plan?.sessions(on: option).filter { $0.id != session.id }.isEmpty ?? true))
                                        .id(option)
                                        .onTapGesture { day = option }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .onAppear {
                            if let selected = quickDays.first(where: { Calendar.current.isDate($0, inSameDayAs: day) }) {
                                proxy.scrollTo(selected, anchor: .center)
                            }
                        }
                    }
                    DatePicker("Another day", selection: $day, in: range, displayedComponents: .date)
                } header: {
                    Text("New day")
                } footer: {
                    Text("A dot means another run is planned that day.")
                }

                Section {
                    Toggle("Shift the next runs too", isOn: $shift)
                } footer: {
                    Text("Keeps a rest day next to key sessions and long runs, and never two runs on one day. Only that week changes; the race stays where it is.")
                }

                Section("What changes") {
                    if moves.isEmpty {
                        Text("Pick a different day.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(moves) { move in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(move.title).font(.subheadline.weight(.semibold))
                                if let to = move.to {
                                    Text("\(move.from.formatted(.dateTime.weekday(.abbreviated).day())) → \(to.formatted(.dateTime.weekday(.abbreviated).day()))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("Dropped: no free day left that week")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            Image(systemName: move.to == nil ? "xmark.circle" : "arrow.right.circle")
                                .foregroundStyle(move.to == nil ? Color.orange : Theme.blue)
                        }
                    }
                }

                Section {
                    Button("Skip this run", role: .destructive) { confirmSkip = true }
                } footer: {
                    Text("Takes it out of the plan. The weekly update counts what you actually ran.")
                }
            }
            .navigationTitle("Move \(session.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") {
                        store.move(session, to: day, shiftFollowing: shift, runs: health.runs)
                        dismiss()
                    }
                    .disabled(moves.isEmpty)
                }
            }
            .confirmationDialog("Skip \(session.title)?", isPresented: $confirmSkip, titleVisibility: .visible) {
                Button("Skip this run", role: .destructive) {
                    store.skip(session)
                    dismiss()
                    onSkip()
                }
            }
        }
    }
}

private struct DayChip: View {
    let date: Date
    let selected: Bool
    let isOwnDay: Bool
    let hasRun: Bool

    var body: some View {
        VStack(spacing: 3) {
            Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(.caption2.weight(.bold))
            Text(date.formatted(.dateTime.day()))
                .font(.headline)
                .monospacedDigit()
            Circle()
                .fill(hasRun ? (selected ? Color.white : Theme.flame) : Color.clear)
                .frame(width: 5, height: 5)
        }
        .frame(width: 46, height: 62)
        .foregroundStyle(selected ? Color.white : (isOwnDay ? Color.secondary : Color.primary))
        .background(selected ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color(.secondarySystemBackground)),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if isOwnDay && !selected {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3]))
            }
        }
        .contentShape(Rectangle())
    }
}
