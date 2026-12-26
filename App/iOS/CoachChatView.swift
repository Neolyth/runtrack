import RunTrackCore
import SwiftUI

/// Ask the coach anything about the plan, a session or how a run went.
struct CoachChatView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var store: PlanStore
    @State private var draft = ""
    @FocusState private var focused: Bool

    private let suggestions = [
        String(localized: "How did my last week go?"),
        String(localized: "Why is this week's key session important?"),
        String(localized: "I feel tired. Should I still run today?"),
        String(localized: "Is my target time realistic?"),
    ]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !store.hasCoachKey {
                        Label("The coach needs an Anthropic API key. Add one in Settings.", systemImage: "key.fill")
                            .font(.subheadline)
                            .card()
                    }
                    if store.chat.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Ask about your plan, a session, or how a run felt. The coach sees your goal, your plan and your recent runs, and remembers what you tell it about colds, holidays or sore legs.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            ForEach(suggestions, id: \.self) { suggestion in
                                Button {
                                    send(suggestion)
                                } label: {
                                    Text(suggestion)
                                        .font(.subheadline)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(Theme.climb.opacity(0.12), in: Capsule())
                                        .foregroundStyle(Theme.climb)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    ForEach(store.chat) { message in
                        Bubble(message: message).id(message.id)
                    }
                    if store.isCoachThinking {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Thinking…").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .id("thinking")
                    }
                    if let error = store.coachError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
                .padding()
            }
            .background(Theme.background)
            .onChange(of: store.chat.count) { _, _ in
                withAnimation { proxy.scrollTo(store.chat.last?.id, anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                TextField("Ask your coach", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Button {
                    send(draft)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(Theme.climb)
                }
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || store.isCoachThinking || !store.hasCoachKey)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .navigationTitle("Coach")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            NavigationLink(value: CoachMemoryRoute()) {
                Label("What your coach knows", systemImage: "brain.head.profile")
            }
            if !store.chat.isEmpty {
                Button("Clear") { store.clearChat() }
            }
        }
    }

    private func send(_ text: String) {
        let question = text
        draft = ""
        focused = false
        Task { await store.ask(question, runs: health.runs) }
    }
}

private struct Bubble: View {
    let message: CoachMessage

    var body: some View {
        let mine = message.role == .user
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 4) {
                if !mine {
                    Label("Coach", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.climb)
                }
                Text(message.text)
                    .font(.subheadline)
                    .foregroundStyle(mine ? Color.white : Color.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let noted = message.noted {
                    Label("Noted: \(noted.joined(separator: ", "))", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(mine ? AnyShapeStyle(Theme.climb.gradient) : AnyShapeStyle(Theme.cardBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if !mine { Spacer(minLength: 40) }
        }
    }
}
