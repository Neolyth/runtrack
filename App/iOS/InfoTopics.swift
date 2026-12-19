import RunTrackCore
import SwiftUI

/// A short explanation behind an ⓘ button: what something means, with examples.
struct InfoTopic: Identifiable {
    struct Item: Identifiable {
        var symbol: String
        var tint: Color
        var title: String
        var text: String
        var example: String?
        var id: String { title }
    }

    var id: String
    var title: String
    var intro: String
    var items: [Item]
    var footer: String?
}

/// A small ⓘ that opens an explanation.
struct InfoButton: View {
    let topic: InfoTopic
    @State private var shown = false

    var body: some View {
        Button {
            shown = true
        } label: {
            Image(systemName: "info.circle")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.blue)
                .padding(4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("About \(topic.title)"))
        .sheet(isPresented: $shown) {
            InfoSheet(topic: topic)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

struct InfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let topic: InfoTopic

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(topic.intro)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(topic.items) { item in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: item.symbol)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(item.tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline)
                                Text(item.text)
                                    .font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let example = item.example {
                                    Label(example, systemImage: "text.quote")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    if let footer = topic.footer {
                        Text(footer)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding()
            }
            .navigationTitle(topic.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

extension InfoTopic {
    /// The colored bars at the top of the plan.
    static var phases: InfoTopic {
        InfoTopic(
            id: "phases",
            title: String(localized: "Training phases"),
            intro: String(localized: "Each bar is one week of your plan. Its height shows the planned distance, its color the phase. The dot marks this week; faded bars are behind you."),
            items: [
                Item(symbol: "square.stack.3d.up.fill", tint: PlanPhase.base.tint, title: PlanPhase.base.name,
                     text: String(localized: "Mostly easy running, a little more each week, with strides to stay quick on your feet. This builds the engine everything else depends on."),
                     example: String(localized: "Example week: 3 easy runs and a long run, all at a pace where you can talk.")),
                Item(symbol: "chart.line.uptrend.xyaxis", tint: PlanPhase.build.tint, title: PlanPhase.build.name,
                     text: String(localized: "Distance keeps growing and one or two faster sessions come in, such as tempo runs and intervals."),
                     example: String(localized: "Example: 2 km warm up, 3 × 1.6 km at threshold pace, 1:30 jog between, cool down.")),
                Item(symbol: "flame.fill", tint: PlanPhase.peak.tint, title: PlanPhase.peak.name,
                     text: String(localized: "The hardest weeks: the longest long runs and sessions at race pace, so race day feels familiar."),
                     example: String(localized: "Example: a long run with the last 5 km at race pace.")),
                Item(symbol: "leaf.fill", tint: PlanPhase.taper.tint, title: PlanPhase.taper.name,
                     text: String(localized: "Less distance, a little speed kept. Your body recovers and you arrive fresh."),
                     example: String(localized: "Example: the long run drops from 18 to 12 km, with a few short fast stretches.")),
                Item(symbol: "flag.checkered", tint: PlanPhase.race.tint, title: PlanPhase.race.name,
                     text: String(localized: "Short, easy runs and a shakeout the day before. Then race day."), example: nil),
            ],
            footer: String(localized: "Every fourth week is easier (\"recovery week\"): about a quarter less distance, so the work of the weeks before can sink in.")
        )
    }

    /// The kinds of sessions in a plan.
    static var sessions: InfoTopic {
        InfoTopic(
            id: "sessions",
            title: String(localized: "Kinds of runs"),
            intro: String(localized: "Each run in your plan has a job. Running it at the right effort matters more than the exact pace."),
            items: [
                Item(symbol: SessionKind.easy.symbol, tint: SessionKind.easy.tint, title: String(localized: "Easy run"),
                     text: String(localized: "Relaxed, conversational running. Most of your week. It builds endurance and helps you recover."),
                     example: String(localized: "You can speak full sentences. If not, slow down, even on hills.")),
                Item(symbol: SessionKind.strides.symbol, tint: SessionKind.strides.tint, title: String(localized: "Strides"),
                     text: String(localized: "An easy run with a few 20-second fast, smooth bursts at the end. Not a sprint, just quick and relaxed."),
                     example: String(localized: "6 × 20 s quick, 60 s walk or jog between.")),
                Item(symbol: SessionKind.long.symbol, tint: SessionKind.long.tint, title: String(localized: "Long run"),
                     text: String(localized: "The longest run of the week at an easy pace. It teaches your body to keep going."),
                     example: String(localized: "Take water or a gel when it lasts over 75 minutes.")),
                Item(symbol: SessionKind.tempo.symbol, tint: SessionKind.tempo.tint, title: String(localized: "Tempo and threshold"),
                     text: String(localized: "Comfortably hard: the fastest pace you could hold for about an hour. It raises the speed you can sustain."),
                     example: String(localized: "You can say a few words, but not chat.")),
                Item(symbol: SessionKind.intervals.symbol, tint: SessionKind.intervals.tint, title: String(localized: "Intervals"),
                     text: String(localized: "Hard repeats with easy jogs between. They make you faster and stronger at high effort."),
                     example: String(localized: "5 × 1 km at about your 5K pace, 2 min jog between.")),
                Item(symbol: SessionKind.racePace.symbol, tint: SessionKind.racePace.tint, title: String(localized: "Race pace and progression"),
                     text: String(localized: "Running at your goal pace, or getting faster through the run, so the race feels familiar."),
                     example: String(localized: "8 km: 4 easy, 2 steady, 2 strong.")),
            ],
            footer: String(localized: "Warm up and cool down are easy jogging. You can change any session's steps with Edit, or ask your coach.")
        )
    }

    /// Pace zones and where they come from.
    static func paces(_ paces: TrainingPaces?) -> InfoTopic {
        func range(_ r: PaceRange?) -> String { r.map { "\($0.formatted) /km" } ?? "" }
        return InfoTopic(
            id: "paces",
            title: String(localized: "Your paces"),
            intro: String(localized: "Your paces come from your fitness score (VDOT, by the coach Jack Daniels), estimated from your best recent runs. When you get faster, the plan updates them."),
            items: [
                Item(symbol: "tortoise.fill", tint: Theme.teal, title: String(localized: "Easy and long"),
                     text: String(localized: "Most of your running. A range on purpose: slower is fine."), example: range(paces?.easy)),
                Item(symbol: "gauge.with.dots.needle.33percent", tint: Theme.blue, title: String(localized: "Marathon"),
                     text: String(localized: "Steady, for long stretches in long runs."), example: range(paces?.marathon)),
                Item(symbol: "speedometer", tint: Theme.climb, title: String(localized: "Threshold"),
                     text: String(localized: "Comfortably hard, about one hour's race effort."), example: range(paces?.threshold)),
                Item(symbol: "repeat", tint: Theme.flame, title: String(localized: "Interval"),
                     text: String(localized: "Hard, about 5K race effort, in repeats of 2 to 5 minutes."), example: range(paces?.interval)),
                Item(symbol: "hare.fill", tint: Theme.energy, title: String(localized: "Fast repeat"),
                     text: String(localized: "Quick and relaxed, for short repeats and strides."), example: range(paces?.repetition)),
            ],
            footer: String(localized: "Heat, hills, wind and tired legs make the same effort slower. On those days run by feel and heart rate, not by the watch.")
        )
    }

    /// "Where you're at" on the plan.
    static var assessment: InfoTopic {
        InfoTopic(
            id: "assessment",
            title: String(localized: "Where you're at"),
            intro: String(localized: "Before building your plan, the app and your coach look at your runs in Apple Health from the last 12 weeks. Runs saved twice by different apps count once."),
            items: [
                Item(symbol: "checkmark.seal.fill", tint: Theme.teal, title: String(localized: "Strengths"),
                     text: String(localized: "What already works, so the plan builds on it."), example: String(localized: "\"Consistent: you ran in 11 of the last 12 weeks.\"")),
                Item(symbol: "scope", tint: Theme.energy, title: String(localized: "Focus areas"),
                     text: String(localized: "What the plan works on, such as endurance, easy runs that are too fast, or a big jump in distance."),
                     example: String(localized: "\"Easy runs too hard: your slow runs have almost the same heart rate as your fast ones.\"")),
                Item(symbol: "stopwatch", tint: Theme.blue, title: String(localized: "Race time today"),
                     text: String(localized: "What your recent runs predict for the race distance now. Training should bring it down."), example: nil),
            ],
            footer: String(localized: "The plan checks itself every week and after every run, and adjusts the weeks ahead.")
        )
    }

    /// The fit score of a route for a session.
    static var routeFit: InfoTopic {
        InfoTopic(
            id: "routeFit",
            title: String(localized: "How well a route fits"),
            intro: String(localized: "The score out of 100 compares the route with the session you picked it for."),
            items: [
                Item(symbol: "ruler", tint: Theme.blue, title: String(localized: "Length"),
                     text: String(localized: "Close to the session's distance is best. A loop of half the length can be run twice."), example: nil),
                Item(symbol: "mountain.2.fill", tint: Theme.climb, title: String(localized: "Hills"),
                     text: String(localized: "Fast sessions want flat ground to hold the pace. Long runs like gentle hills. Easy runs don't mind."), example: nil),
                Item(symbol: "arrow.triangle.turn.up.right.diamond.fill", tint: Theme.teal, title: String(localized: "Turns"),
                     text: String(localized: "For repeats, a long stretch without turns helps. Fewer turns are easier to follow."), example: nil),
                Item(symbol: "arrow.triangle.capsulepath", tint: Theme.energy, title: String(localized: "Loop"),
                     text: String(localized: "Ending where you started is handy, especially when you run without your phone."), example: nil),
            ],
            footer: String(localized: "85 and up: great fit. 70 to 84: good. 50 to 69: fair. Open the map to see the whole route, and tap places to make it pass them.")
        )
    }

    /// The coach's voice during a run.
    static var voice: InfoTopic {
        InfoTopic(
            id: "voice",
            title: String(localized: "Coach voice"),
            intro: String(localized: "During a run your coach talks to you through your earbuds, on the iPhone and the Watch. Music gets quieter while it speaks."),
            items: [
                Item(symbol: "list.number", tint: Theme.blue, title: String(localized: "Steps"),
                     text: String(localized: "Each new step, its length and target pace, and a countdown before it ends."),
                     example: String(localized: "\"Rep 2 of 3, 1 kilometer. Target pace about 4 minutes 55.\"")),
                Item(symbol: "speedometer", tint: Theme.flame, title: String(localized: "Pace"),
                     text: String(localized: "When you are clearly faster or slower than the step's target, and when you're back on pace."),
                     example: String(localized: "\"A bit fast: 4 minutes 35 per kilometer. Ease off to about 4 minutes 55.\"")),
                Item(symbol: "heart.fill", tint: Theme.heart, title: String(localized: "Heart rate"),
                     text: String(localized: "On easy runs, when your heart rate stays above four fifths of your max for a while. Needs the Watch."),
                     example: String(localized: "\"Heart rate 158, above your easy limit of 150. Slow down a little.\"")),
                Item(symbol: "flag.fill", tint: Theme.teal, title: String(localized: "Each kilometer"),
                     text: String(localized: "The kilometer's time, your average pace, and how far is left. Quiet during fast repeats."),
                     example: String(localized: "\"Kilometer 3: 5 minutes 42. Average 5 minutes 45. 5 kilometers to go.\"")),
                Item(symbol: "drop.fill", tint: .orange, title: String(localized: "Fuel"),
                     text: String(localized: "On runs over an hour, when to take a gel or a few gulps of sports drink. The Watch taps twice and shows it, also without earbuds."),
                     example: String(localized: "\"Time to fuel: take a gel or a few gulps of your drink, with some water.\"")),
            ],
            footer: String(localized: "Max heart rate: the highest your heart reaches in an all-out effort. The app estimates it from your age (208 − 0.7 × age) or your hardest runs. If you know yours from a test or a race, set it here.")
        )
    }

    /// Gels and sports drink on longer runs.
    static var fuel: InfoTopic {
        InfoTopic(
            id: "fuel",
            title: String(localized: "Fuel on the run"),
            intro: String(localized: "Your body stores enough energy for about an hour of running. On longer runs, a little sugar along the way keeps you from running out of energy late in the run."),
            items: [
                Item(symbol: "clock", tint: Theme.teal, title: String(localized: "Under an hour"),
                     text: String(localized: "Nothing needed. Eat something light one to three hours before, and drink water when it is hot."),
                     example: nil),
                Item(symbol: "drop.fill", tint: .orange, title: String(localized: "Over an hour"),
                     text: String(localized: "First gel at about 40 minutes, because it takes a while to work, then one every 30 minutes. Nothing in the last 15 minutes. That is about 30 to 60 g of carbohydrate an hour."),
                     example: String(localized: "90 minutes: gels at 40 and 70 minutes.")),
                Item(symbol: "waterbottle.fill", tint: Theme.blue, title: String(localized: "Gel or drink"),
                     text: String(localized: "Take each gel with a few sips of water. A sports drink mix does the same job: a few gulps instead of each gel."),
                     example: nil),
                Item(symbol: "flask.fill", tint: Theme.climb, title: String(localized: "Practise first"),
                     text: String(localized: "The stomach needs to get used to it. Try gels on long training runs, half a gel at first, and never try a new one on race day."),
                     example: nil),
            ],
            footer: String(localized: "General advice for healthy runners, not medical advice. The coach reminds you during the run; you can turn that off in Settings > Coach voice.")
        )
    }
}
