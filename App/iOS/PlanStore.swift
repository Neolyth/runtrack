import Foundation
import RunTrackCore

/// The runner's training plan and their conversation with the coach. Both are kept as
/// JSON files in the app's own storage (Apple Health has no place for plans).
@MainActor
final class PlanStore: ObservableObject {
    @Published private(set) var plan: TrainingPlan?
    @Published private(set) var chat: [CoachMessage] = []
    @Published private(set) var isCoachThinking = false
    @Published private(set) var isReviewing = false
    @Published var coachError: String?
    @Published private(set) var hasCoachKey = CoachService.apiKey != nil

    private let planURL: URL
    private let chatURL: URL

    init() {
        let folder = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        planURL = folder.appendingPathComponent("plan.json")
        chatURL = folder.appendingPathComponent("coach-chat.json")
        if AppMode.isDemo {
            if AppMode.screen != "plan-empty" {
                plan = DemoData.plan(now: Date())
                chat = DemoData.chat
            }
            hasCoachKey = true
            return
        }
        plan = Self.load(TrainingPlan.self, from: planURL)
        chat = Self.load([CoachMessage].self, from: chatURL) ?? []
        WatchSync.shared.activate()
        syncWatch()
    }

    // MARK: Plan

    func createPlan(goal: TrainingGoal, runs: [RunSummary]) {
        plan = PlanGenerator.makePlan(goal: goal, runs: runs, now: Date())
        chat = []
        save()
        Task { await reviewPlan(runs: runs) }
    }

    /// Weekly adaptation, run whenever new runs arrive from Health.
    func refresh(runs: [RunSummary]) {
        guard let plan, !AppMode.isDemo else { return }
        let adapted = PlanGenerator.adapt(plan, runs: runs, now: Date())
        if adapted != plan {
            self.plan = adapted
            save()
        } else {
            syncWatch()
        }
    }

    func endPlan() {
        plan = nil
        chat = []
        save()
    }

    // MARK: Coach

    /// Asks the coach for its words on a new plan. Without a key, the app writes a short summary itself.
    func reviewPlan(runs: [RunSummary]) async {
        guard let current = plan else { return }
        guard CoachService.apiKey != nil else {
            plan?.coachNote = Coach.offlineReview(plan: current, now: Date())
            save()
            return
        }
        isReviewing = true
        defer { isReviewing = false }
        do {
            let context = Coach.context(plan: current, runs: runs, now: Date())
            let note = try await CoachService.send(context: context, conversation: [CoachMessage(role: .user, text: Coach.planReviewRequest)])
            plan?.coachNote = note
            coachError = nil
        } catch {
            plan?.coachNote = Coach.offlineReview(plan: current, now: Date())
            coachError = error.localizedDescription
        }
        save()
    }

    func ask(_ question: String, runs: [RunSummary]) async {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let plan, !question.isEmpty, !isCoachThinking else { return }
        chat.append(CoachMessage(role: .user, text: question))
        saveChat()
        isCoachThinking = true
        defer { isCoachThinking = false }
        do {
            // The last few exchanges are enough context, and keep each request cheap.
            var conversation = Array(chat.suffix(12))
            while conversation.first?.role == .assistant { conversation.removeFirst() }
            let context = Coach.context(plan: plan, runs: runs, now: Date())
            let answer = try await CoachService.send(context: context, conversation: conversation)
            chat.append(CoachMessage(role: .assistant, text: answer))
            coachError = nil
        } catch {
            coachError = error.localizedDescription
        }
        saveChat()
    }

    func clearChat() {
        chat = []
        saveChat()
    }

    func setCoachKey(_ key: String) {
        CoachService.setKey(key)
        hasCoachKey = CoachService.apiKey != nil
    }

    // MARK: Storage

    private func save() {
        Self.store(plan, at: planURL)
        saveChat()
        syncWatch()
    }

    private func saveChat() {
        guard !AppMode.isDemo else { return }
        Self.store(chat, at: chatURL)
    }

    private func syncWatch() {
        guard !AppMode.isDemo else { return }
        WatchSync.shared.send(plan.map { WatchPlan(plan: $0, now: Date()) })
    }

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private static func store<T: Encodable>(_ value: T?, at url: URL) {
        guard !AppMode.isDemo else { return }
        guard let value else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
