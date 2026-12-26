import Foundation
import RunTrackCore

/// The runner's training plan and their conversation with the coach. Both are kept as
/// JSON files in the app's own storage (Apple Health has no place for plans).
@MainActor
final class PlanStore: ObservableObject {
    @Published private(set) var plan: TrainingPlan?
    @Published private(set) var chat: [CoachMessage] = []
    /// What the runner told the coach. It outlives the plan and the chat.
    @Published private(set) var memory: [CoachNote] = []
    @Published private(set) var isCoachThinking = false
    @Published private(set) var isReviewing = false
    /// The coach is checking the runs before a new plan is built.
    @Published private(set) var isPreparing = false
    /// The coach is writing its follow-up on the latest run.
    @Published private(set) var isFollowingUp = false
    @Published var coachError: String?
    /// The plan was made by an earlier version, before runs were checked for double entries.
    @Published private(set) var builtBeforeDataCheck = false
    @Published private(set) var hasCoachKey = CoachService.apiKey != nil

    /// The runs last read from Health, so the Watch learns which sessions are done. Nil until then.
    private var knownRuns: [RunSummary]?

    private static let dataCheckKey = "planBuiltWithDataCheck"
    private let planURL: URL
    private let chatURL: URL
    private let pastURL: URL
    private let memoryURL: URL
    /// What plans before the current one asked for, while there is no plan to keep it in.
    private var pastWeeks: [PlanWeek] = []

    private static var folder: URL {
        (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
    }

    /// The plan as last saved, for the widget update in the background.
    static var savedPlan: TrainingPlan? {
        load(TrainingPlan.self, from: folder.appendingPathComponent("plan.json"))
    }

    init() {
        let folder = Self.folder
        planURL = folder.appendingPathComponent("plan.json")
        chatURL = folder.appendingPathComponent("coach-chat.json")
        pastURL = folder.appendingPathComponent("past-plan-weeks.json")
        memoryURL = folder.appendingPathComponent("coach-memory.json")
        if AppMode.isDemo {
            if AppMode.screen != "plan-empty" {
                plan = DemoData.plan(now: Date())
                chat = DemoData.chat
                memory = DemoData.memory(now: Date())
            }
            hasCoachKey = true
            return
        }
        plan = Self.load(TrainingPlan.self, from: planURL)
        chat = Self.load([CoachMessage].self, from: chatURL) ?? []
        memory = Self.load([CoachNote].self, from: memoryURL) ?? []
        pastWeeks = Self.load([PlanWeek].self, from: pastURL) ?? []
        builtBeforeDataCheck = plan != nil && !UserDefaults.standard.bool(forKey: Self.dataCheckKey)
        syncWatch()
    }

    // MARK: What the coach knows

    /// What the coach asked for, now and in earlier plans, matched with the runs. Everything
    /// that judges runs should start from this.
    func knowledge(runs: [RunSummary]) -> CoachKnowledge {
        CoachKnowledge(plan: plan, earlier: pastWeeks, notes: memory, runs: runs, now: Date())
    }

    /// Adds a note, or changes the one with the same id.
    func remember(_ note: CoachNote) {
        if let index = memory.firstIndex(where: { $0.id == note.id }) {
            memory[index] = note
        } else {
            memory.append(note)
        }
        Self.store(memory, at: memoryURL)
    }

    func forget(_ note: CoachNote) {
        memory.removeAll { $0.id == note.id }
        Self.store(memory, at: memoryURL)
    }

    // MARK: Plan

    /// Builds a new plan. With a coach key, the coach first checks the runs for problems
    /// (copies the app missed, walks logged as runs, GPS errors) and sets the starting point.
    func createPlan(goal: TrainingGoal, runs: [RunSummary], duplicates: [DuplicateGroup]) {
        guard !isPreparing else { return }
        chat = []
        Task { await buildPlan(goal: goal, runs: runs, duplicates: duplicates) }
    }

    private func buildPlan(goal: TrainingGoal, runs: [RunSummary], duplicates: [DuplicateGroup]) async {
        isPreparing = true
        defer { isPreparing = false }
        let now = Date()
        let merged = duplicates.reduce(0) { $0 + $1.dropped.count }
        var calibration: PlanCalibration?
        if CoachService.apiKey != nil {
            let raw = FitnessAssessor.assess(runs: runs, goal: goal, now: now, duplicatesMerged: merged, knowledge: knowledge(runs: runs))
            let context = Coach.dataContext(runs: runs, duplicates: duplicates, goal: goal, assessment: raw, notes: memory, now: now)
            do {
                calibration = try await CoachService.calibrate(context: context)
                coachError = nil
            } catch {
                coachError = String(localized: "The coach could not check your runs, so the plan uses the app's own numbers. (\(error.localizedDescription))")
            }
        }
        plan = PlanGenerator.makePlan(goal: goal, runs: runs, now: now, duplicatesMerged: merged, calibration: calibration,
                                      pastWeeks: plan?.weeksBehind(runs: runs, now: now) ?? pastWeeks, notes: memory)
        builtBeforeDataCheck = false
        UserDefaults.standard.set(true, forKey: Self.dataCheckKey)
        save()
        await reviewPlan(runs: runs)
    }

    /// Runs whenever runs arrive from Health: the weekly check, a reaction to each new run,
    /// moving a missed key session, and the coach's follow-up on the latest run.
    /// `review` looks up how the parts of a structured session went.
    func refresh(runs: [RunSummary], review: @escaping (RunSummary, PlannedSession?) async -> SessionReview?) {
        knownRuns = runs
        guard var current = plan, !AppMode.isDemo, !isPreparing else { return }
        let now = Date()
        current = PlanGenerator.adapt(current, notes: memory, runs: runs, now: now)
        var latest: (run: RunSummary, session: PlannedSession?, notes: [String])?
        for run in PlanGenerator.unreviewedRuns(in: current, runs: runs, now: now) {
            let statuses = current.statuses(runs: runs, now: now)
            let session = current.allSessions.first { statuses[$0.id]?.run?.id == run.id }
            let result = PlanGenerator.react(current, to: run, runs: runs, now: now)
            current = result.plan
            latest = (run, session, result.notes)
        }
        current = PlanGenerator.rescheduleMissed(current, notes: memory, runs: runs, now: now).plan
        if current != plan {
            plan = current
            save()
        } else {
            syncWatch()
        }
        // Only follow up on a run from the last two days, not on a pile found after a long break.
        if let latest, now.timeIntervalSince(latest.run.startDate) < 2 * 86_400 {
            Task {
                let parts = await review(latest.run, latest.session)
                await followUp(on: latest.run, session: latest.session, changes: latest.notes, review: parts, runs: runs)
            }
        }
    }

    /// The coach's words on a run that just came in, also added to the chat.
    func followUp(on run: RunSummary, session: PlannedSession?, changes: [String], review: SessionReview?, runs: [RunSummary]) async {
        guard let current = plan else { return }
        var text = (changes + (review.map { [$0.headline] + $0.notes + [$0.nextTime].compactMap { $0 } } ?? [])).joined(separator: " ")
        if CoachService.apiKey != nil {
            isFollowingUp = true
            defer { isFollowingUp = false }
            do {
                let context = Coach.context(plan: current, notes: memory, runs: runs, now: Date())
                let request = Coach.runFeedbackRequest(run: run, session: session, changes: changes, review: review)
                text = try await CoachService.send(context: context, conversation: [CoachMessage(role: .user, text: request)])
            } catch {
                coachError = error.localizedDescription
            }
        }
        guard !text.isEmpty else { return }
        plan?.lastRunFeedback = RunFeedback(runID: run.id, date: Date(), text: text)
        let title = session?.title ?? String(localized: "Extra run")
        chat.append(CoachMessage(role: .user, text: "\(title): \(RunFormat.kilometersShort(run.distanceMeters)) km, \(RunFormat.pace(run.pace)) /km"))
        chat.append(CoachMessage(role: .assistant, text: text))
        save()
    }

    // MARK: Changing a session

    /// Replaces one session (new steps, a route) and sends the change to the Watch.
    func update(_ session: PlannedSession) {
        guard var current = plan else { return }
        for w in current.weeks.indices {
            if let i = current.weeks[w].sessions.firstIndex(where: { $0.id == session.id }) {
                current.weeks[w].sessions[i] = session
            }
        }
        plan = current
        save()
    }

    /// What moving a session would change, without saving it.
    func previewMove(_ session: PlannedSession, to day: Date, shiftFollowing: Bool, runs: [RunSummary]) -> [SessionMove] {
        guard let current = plan else { return [] }
        return PlanGenerator.move(current, sessionID: session.id, to: day, shiftFollowing: shiftFollowing, runs: runs, now: Date()).moves
    }

    /// Moves a session to another day, and the next ones with it when asked. The weekly
    /// update keeps the new days.
    func move(_ session: PlannedSession, to day: Date, shiftFollowing: Bool, runs: [RunSummary]) {
        guard let current = plan else { return }
        let result = PlanGenerator.move(current, sessionID: session.id, to: day, shiftFollowing: shiftFollowing, runs: runs, now: Date())
        guard !result.moves.isEmpty else { return }
        plan = result.plan
        save()
    }

    /// Takes a session out of the plan.
    func skip(_ session: PlannedSession) {
        guard let current = plan else { return }
        plan = PlanGenerator.skip(current, sessionID: session.id, now: Date())
        save()
    }

    func setRoute(_ routeID: UUID?, for session: PlannedSession) {
        var changed = session
        changed.routeID = routeID
        update(changed)
    }

    /// Asks the coach to rewrite a session. The runner sees the result before it is used.
    func proposeChange(to session: PlannedSession, wish: String, runs: [RunSummary]) async throws -> Coach.SessionProposal {
        guard let current = plan else { throw Coach.ResponseError.empty }
        let context = Coach.context(plan: current, notes: memory, runs: runs, now: Date())
        let request = Coach.sessionEditRequest(session: session, paces: current.paces, wish: wish)
        let text = try await CoachService.send(context: context, conversation: [CoachMessage(role: .user, text: request)], schema: Coach.sessionSchema)
        return try Coach.parseSession(text, paces: current.paces)
    }

    /// Sends the voice settings (and heart rate) to the Watch after they change in Settings.
    func voiceSettingsChanged() {
        syncWatch()
    }

    func endPlan() {
        // The coach still knows what it asked for.
        if let plan, !AppMode.isDemo {
            pastWeeks = plan.weeksBehind(runs: knownRuns ?? [], now: Date())
            Self.store(pastWeeks, at: pastURL)
        }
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
            let context = Coach.context(plan: current, notes: memory, runs: runs, now: Date())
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
            // The coach answers and says what to keep in mind, by the numbers of this list.
            let known = memory
            conversation[conversation.count - 1].text += "\n\n" + Coach.chatInstructions
            let context = Coach.context(plan: plan, notes: known, runs: runs, now: Date())
            let text = try await CoachService.send(context: context, conversation: conversation, schema: Coach.chatSchema)
            let reply = try Coach.parseChat(text, notes: known, now: Date())
            for note in known where !reply.notes.contains(where: { $0.id == note.id }) { forget(note) }
            reply.noted.forEach(remember)
            let noted = reply.noted.map { $0.sentencePart() }
            chat.append(CoachMessage(role: .assistant, text: reply.answer, noted: noted.isEmpty ? nil : noted))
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
        WatchSync.send(plan.map { WatchPlan(plan: $0, now: Date(), runs: knownRuns, maxHeartRate: CoachVoice.maxHeartRate, voiceOptions: CoachVoice.options) })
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
