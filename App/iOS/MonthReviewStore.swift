import Foundation
import RunTrackCore

/// The monthly reviews: once a month ends, its numbers and the coach's words are kept here.
@MainActor
final class MonthReviewStore: ObservableObject {
    @Published private(set) var recaps: [MonthRecap] = []
    @Published private(set) var isWriting = false

    private let fileURL: URL = {
        let folder = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return folder.appendingPathComponent("month-reviews.json")
    }()

    init() {
        if AppMode.isDemo {
            recaps = [Self.demo()]
            return
        }
        if let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            recaps = (try? decoder.decode([MonthRecap].self, from: data)) ?? []
        }
    }

    /// The review of last month, shown on Home during the first two weeks of the new month.
    var fresh: MonthRecap? {
        let last = MonthReview.lastFullMonth(before: Date())
        guard let recap = recaps.first(where: { Calendar.current.isDate($0.month, equalTo: last, toGranularity: .month) }),
              Calendar.current.component(.day, from: Date()) <= 14 else { return nil }
        return recap
    }

    /// Writes the review of last month once there are runs for it and it has none yet.
    func refresh(runs: [RunSummary], plan: TrainingPlan?, book: RecordBook, analyses: [UUID: RunAnalysis]) async {
        guard !AppMode.isDemo, !isWriting else { return }
        let month = MonthReview.lastFullMonth(before: Date())
        guard !recaps.contains(where: { Calendar.current.isDate($0.month, equalTo: month, toGranularity: .month) }) else { return }
        let end = Calendar.current.date(byAdding: .month, value: 1, to: month) ?? month
        let records = book.recentRecords(since: month).filter { $0.date < end }.map(\.title)
        let climb = analyses.compactMapValues { $0.hasTrack ? $0.gainMeters : nil }
        var recap = MonthReview.recap(month: month, runs: runs, plan: plan, records: Array(Set(records)).sorted(), climb: climb)
        guard recap.runs > 0 else { return }

        isWriting = true
        defer { isWriting = false }
        recap.coachText = MonthReview.offlineText(for: recap)
        if CoachService.apiKey != nil {
            let context = plan.map { Coach.context(plan: $0, runs: runs, now: Date()) } ?? "The runner has no training plan right now."
            if let text = try? await CoachService.send(context: context, conversation: [CoachMessage(role: .user, text: MonthReview.coachRequest(for: recap))]) {
                recap.coachText = text
            }
        }
        recaps.insert(recap, at: 0)
        recaps.sort { $0.month > $1.month }
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(recaps) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// Last month from the demo runs, for screenshots.
    static func demo() -> MonthRecap {
        let month = MonthReview.lastFullMonth(before: Date())
        let runs = DemoData.runs(now: Date())
        var recap = MonthReview.recap(month: month, runs: runs, plan: nil, records: [String(localized: "5K record"), String(localized: "10K: silver")])
        if recap.runs == 0 {
            recap.runs = 13
            recap.kilometers = 96.4
            recap.seconds = 34_200
            recap.activeDays = 13
            recap.longestStreakDays = 3
            recap.longestRunKm = 14.2
            recap.fastestPace = 318
            recap.fastestRunKm = 5.1
            recap.weeklyKm = [12.4, 22.1, 24.8, 19.6, 17.5]
            recap.runDays = [2, 4, 6, 9, 11, 13, 16, 18, 20, 23, 25, 27, 30]
        }
        recap.previousKilometers = (recap.kilometers * 0.86).rounded()
        recap.previousRuns = max(1, recap.runs - 2)
        recap.climbMeters = 640
        recap.averageHeartRate = 148
        recap.planDone = 12
        recap.planPlanned = 13
        recap.coachText = String(localized: """
        A strong, steady month: 13 runs, almost every planned session done, and your weekly distance grew without big jumps. \
        Your new 5K best shows the faster sessions are working, and your easy runs finally stayed easy, about 10 beats lower than in October. \
        This month, keep the long run growing by a kilometer every second week and protect the easy days, especially after the Tuesday intervals.
        """)
        return recap
    }
}
