import RunTrackCore
import SwiftUI

/// Choose a race, date and target, see where you're at, and create the plan.
struct GoalSetupView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var store: PlanStore
    @Environment(\.dismiss) private var dismiss

    @State private var distance: RaceDistance = .half
    @State private var raceDate = Calendar.current.date(byAdding: .weekOfYear, value: 16, to: Date()) ?? Date()
    @State private var raceName = ""
    @State private var hasTarget = false
    @State private var targetHours = 1
    @State private var targetMinutes = 55
    @State private var runsPerWeek = 4
    @State private var longRunWeekday = 1
    @State private var hasRecentRace = false
    @State private var recentDistance: RaceDistance = .tenK
    @State private var recentHours = 0
    @State private var recentMinutes = 55
    @State private var recentSeconds = 0

    private var goal: TrainingGoal {
        TrainingGoal(distance: distance, raceDate: raceDate,
                     targetTime: hasTarget ? Double(targetHours * 3600 + targetMinutes * 60) : nil,
                     runsPerWeek: runsPerWeek, longRunWeekday: longRunWeekday, raceName: raceName,
                     recentRaceMeters: hasRecentRace ? recentDistance.meters : nil,
                     recentRaceSeconds: hasRecentRace ? Double(recentHours * 3600 + recentMinutes * 60 + recentSeconds) : nil)
    }

    var body: some View {
        let assessment = FitnessAssessor.assess(runs: health.runs, goal: goal, now: Date(),
                                                duplicatesMerged: health.duplicates.reduce(0) { $0 + $1.dropped.count },
                                                knowledge: store.knowledge(runs: health.runs))
        let weeks = max(0, Calendar.current.dateComponents([.weekOfYear], from: Date(), to: raceDate).weekOfYear ?? 0)

        NavigationStack {
            Form {
                Section("Race") {
                    Picker("Distance", selection: $distance) {
                        ForEach(RaceDistance.allCases) { Text($0.shortName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                    DatePicker("Race day", selection: $raceDate, in: minimumDate..., displayedComponents: .date)
                    TextField("Race name (optional)", text: $raceName)
                }

                Section {
                    Toggle("Target time", isOn: $hasTarget.animation())
                    if hasTarget {
                        HStack {
                            Picker("Hours", selection: $targetHours) {
                                ForEach(0..<7) { Text("\($0) h").tag($0) }
                            }
                            Picker("Minutes", selection: $targetMinutes) {
                                ForEach(0..<60) { Text(String(format: "%02d min", $0)).tag($0) }
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(height: 120)
                    }
                } footer: {
                    if let predicted = assessment.predictedTime {
                        Text("Your recent runs point to about \(RunFormat.duration(predicted)) today.")
                    } else {
                        Text("Without a target, the plan aims for a strong, even finish.")
                    }
                }

                Section {
                    Toggle("I raced recently", isOn: $hasRecentRace.animation())
                    if hasRecentRace {
                        Picker("Race", selection: $recentDistance) {
                            ForEach(RaceDistance.allCases) { Text($0.shortName).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        HStack(spacing: 0) {
                            Picker("Hours", selection: $recentHours) {
                                ForEach(0..<7) { Text("\($0) h").tag($0) }
                            }
                            Picker("Minutes", selection: $recentMinutes) {
                                ForEach(0..<60) { Text("\($0) min").tag($0) }
                            }
                            Picker("Seconds", selection: $recentSeconds) {
                                ForEach(0..<60) { Text("\($0) s").tag($0) }
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(height: 120)
                    }
                } footer: {
                    Text("A race or time trial from the last couple of months sets your training paces more precisely than everyday runs.")
                }

                Section("Your week") {
                    Stepper("\(runsPerWeek) runs a week", value: $runsPerWeek, in: 3...6)
                    Picker("Long run on", selection: $longRunWeekday) {
                        ForEach(1...7, id: \.self) { day in
                            Text(Calendar.current.weekdaySymbols[day - 1]).tag(day)
                        }
                    }
                }

                Section {
                    if weeks < distance.recommendedWeeks {
                        Label("\(weeks) weeks is short for a \(distance.name); \(distance.recommendedWeeks) or more is ideal. The plan will focus on what matters most.", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.energy)
                    }
                    ForEach(assessment.findings) { FindingRow(finding: $0) }
                } header: {
                    Text("Where you're at")
                } footer: {
                    Text(store.hasCoachKey ? String(localized: "From \(assessment.runsLast4Weeks) runs in the last 4 weeks, \(String(format: "%.0f", assessment.weeklyKmLast4)) km a week. Before building the plan, your coach checks these runs for problems such as double entries. The plan adapts after every run.") : String(localized: "From \(assessment.runsLast4Weeks) runs in the last 4 weeks, \(String(format: "%.0f", assessment.weeklyKmLast4)) km a week. The plan adapts after every run."))
                }
            }
            .navigationTitle("Your goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    store.createPlan(goal: goal, runs: health.runs, duplicates: health.duplicates)
                    dismiss()
                } label: {
                    (store.plan == nil ? Text("Create my plan") : Text("Replace my plan"))
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal)
                .padding(.bottom, 8)
                .background(.bar)
            }
            .onAppear {
                if AppMode.isDemo {
                    raceName = String(localized: "City Half Marathon")
                    hasTarget = true
                }
            }
        }
    }

    private var minimumDate: Date {
        Calendar.current.date(byAdding: .day, value: 14, to: Date()) ?? Date()
    }
}
