import RunTrackCore
import SwiftUI

struct CoachMemoryRoute: Hashable {}

/// Everything the coach knows about the runner: what they told it, and what follows from the plan.
struct CoachMemoryView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var store: PlanStore
    @State private var editing: CoachNote?

    var body: some View {
        let facts = store.knowledge(runs: health.runs).facts
        List {
            Section {
                if store.memory.isEmpty {
                    Text("Nothing yet. Tell your coach in the chat about a cold, a holiday or a sore knee, or add it here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.memory.sorted { ($0.from ?? $0.notedAt) > ($1.from ?? $1.notedAt) }) { note in
                    Button { editing = note } label: { row(note) }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("Delete", role: .destructive) { store.forget(note) }
                        }
                }
                Button { editing = CoachNote(kind: .illness, text: "", from: Date(), notedAt: Date()) } label: {
                    Label("Add something", systemImage: "plus")
                }
            } header: {
                Text("What you told your coach")
            } footer: {
                Text("Your coach uses this in every answer, and your progress and plan use it to explain slower or missing runs. It is saved on this iPhone and sent to Claude with each question to your coach.")
            }
            if !facts.isEmpty {
                Section("From your plan and runs") {
                    ForEach(facts, id: \.self) { Text(verbatim: $0).font(.subheadline) }
                }
            }
        }
        .navigationTitle("What your coach knows")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { note in
            CoachNoteEditor(note: note, isNew: !store.memory.contains { $0.id == note.id })
        }
    }

    private func row(_ note: CoachNote) -> some View {
        HStack(spacing: 12) {
            Image(systemName: note.kind.symbol)
                .foregroundStyle(Theme.climb)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: note.text)
                Text(verbatim: [note.kind.name, note.dateText()].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

private struct CoachNoteEditor: View {
    @EnvironmentObject private var store: PlanStore
    @Environment(\.dismiss) private var dismiss
    @State var note: CoachNote
    let isNew: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $note.kind) {
                        ForEach(CoachNote.Kind.allCases, id: \.self) { Text(verbatim: $0.name).tag($0) }
                    }
                    TextField("In a few words, such as Cold", text: $note.text)
                }
                Section {
                    Toggle("Has a start date", isOn: has(\.from))
                    if note.from != nil {
                        DatePicker("From", selection: date(\.from), displayedComponents: .date)
                    }
                    Toggle("Has an end date", isOn: has(\.until))
                    if note.until != nil {
                        DatePicker("Until", selection: date(\.until), in: (note.from ?? .distantPast)..., displayedComponents: .date)
                    }
                }
                if !isNew {
                    Button("Delete", role: .destructive) {
                        store.forget(note)
                        dismiss()
                    }
                }
            }
            .navigationTitle(isNew ? String(localized: "Tell your coach") : String(localized: "Change note"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let from = note.from, let until = note.until, until < from { note.until = from }
                        store.remember(note)
                        dismiss()
                    }
                    .disabled(note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func has(_ day: WritableKeyPath<CoachNote, Date?>) -> Binding<Bool> {
        Binding(get: { note[keyPath: day] != nil }, set: { note[keyPath: day] = $0 ? max(Date(), note.from ?? .distantPast) : nil })
    }

    private func date(_ day: WritableKeyPath<CoachNote, Date?>) -> Binding<Date> {
        Binding(get: { note[keyPath: day] ?? Date() }, set: { note[keyPath: day] = $0 })
    }
}
