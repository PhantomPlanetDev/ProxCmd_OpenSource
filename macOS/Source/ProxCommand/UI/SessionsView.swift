import AppKit
import SwiftUI

struct SessionsView: View {
    let library: CardLibrary
    private let store = ResearchSessionStore()
    @State private var sessions: [ResearchSession] = []
    @State private var selectedID: UUID?
    @State private var newName = ""
    @State private var notes = ""
    @State private var selectedCardID: UUID?
    @State private var captures: [CaptureRecord] = []
    @State private var selectedCaptureID: UUID?
    @State private var message: String?
    @State private var deletion = SessionDeletion()

    private var selected: ResearchSession? { sessions.first { $0.id == selectedID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScreenHeading("SESSIONS")
            HStack {
                TextField("New session name", text: $newName).frame(maxWidth: 250)
                Button("Create Session") { create() }
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Sessions are optional.")
                .foregroundStyle(TerminalTheme.secondary)
            if let message { Text(message).foregroundStyle(TerminalTheme.orange) }
            HStack(alignment: .top, spacing: 12) {
                List(sessions, selection: $selectedID) { session in
                    Text(session.name)
                        .lineLimit(2)
                        .tag(session.id)
                        .contextMenu {
                            Button("Export Session JSON") { export(session) }
                            Button("Delete Session…", role: .destructive) { requestDelete(session) }
                        }
                }
                .scrollContentBackground(.hidden)
                .listStyle(.inset)
                .frame(minWidth: 160, idealWidth: 200, maxWidth: 220)
                if let selected {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(selected.name).font(.system(size: 17, weight: .medium, design: .monospaced))
                            Text("Created \(selected.createdAt.formatted())")
                                .foregroundStyle(TerminalTheme.secondary)
                            Text("NOTES")
                            TextEditor(text: $notes).frame(minHeight: 120)
                                .scrollContentBackground(.hidden)
                                .background(TerminalTheme.background)
                            Button("Save Notes") { updateNotes(selected) }
                            HStack {
                                Picker("Link Library Item", selection: $selectedCardID) {
                                    Text("Select record").tag(nil as UUID?)
                                    ForEach(library.cards) { card in Text(card.name).tag(card.id as UUID?) }
                                }
                                Button("Link") { linkCard(selected) }
                                    .disabled(selectedCardID == nil)
                            }
                            if !captures.isEmpty {
                                HStack {
                                    Picker("Link Capture", selection: $selectedCaptureID) {
                                        Text("Select capture").tag(nil as UUID?)
                                        ForEach(captures) { capture in Text(capture.name).tag(capture.id as UUID?) }
                                    }
                                    Button("Link") { linkCapture(selected) }
                                        .disabled(selectedCaptureID == nil)
                                }
                            }
                            if !selected.references.isEmpty {
                                Text("LINKED RECORDS").foregroundStyle(TerminalTheme.orange)
                                ForEach(selected.references) { reference in
                                    Text("\(reference.kind.rawValue.capitalized) · \(reference.label)")
                                }
                            }
                            Button("Export Session JSON") { export(selected) }
                            Button("Delete Session…", role: .destructive) { requestDelete(selected) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text(sessions.isEmpty ? "No sessions yet" : "Select a session")
                        .foregroundStyle(TerminalTheme.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .onAppear(perform: reload)
        .onChange(of: selectedID) { _, _ in notes = selected?.notes ?? "" }
        .confirmationDialog("Delete Session?", isPresented: Binding(
            get: { deletion.pending != nil },
            set: { if !$0 { deletion.cancel() } }
        ), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                do {
                    let deleted = try deletion.confirm()
                    if selectedID == deleted { selectedID = nil; notes = "" }
                    reload()
                    message = nil
                } catch { message = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) { deletion.cancel() }
        } message: {
            Text("“\(deletion.pending?.name ?? "")” will be permanently deleted. Linked Library records, captures and exported files will be kept.")
        }
    }

    private func requestDelete(_ session: ResearchSession) {
        do { try deletion.request(session); message = nil }
        catch { message = error.localizedDescription }
    }

    private func create() {
        do {
            let session = try store.create(name: newName)
            newName = ""
            reload()
            selectedID = session.id
            notes = session.notes
            message = nil
        } catch { message = error.localizedDescription }
    }

    private func updateNotes(_ session: ResearchSession) {
        var updated = session
        updated.notes = notes
        updated.updatedAt = Date()
        save(updated)
    }

    private func linkCard(_ session: ResearchSession) {
        guard let card = library.cards.first(where: { $0.id == selectedCardID }) else { return }
        var updated = session
        guard !updated.references.contains(where: { $0.kind == .card && $0.resourceID == card.id.uuidString }) else { return }
        updated.references.append(ResearchReference(id: UUID(), kind: .card,
                                                    resourceID: card.id.uuidString, label: card.name,
                                                    linkedAt: Date()))
        updated.updatedAt = Date()
        save(updated)
    }

    private func linkCapture(_ session: ResearchSession) {
        guard let capture = captures.first(where: { $0.id == selectedCaptureID }) else { return }
        var updated = session
        guard !updated.references.contains(where: { $0.kind == .capture && $0.resourceID == capture.id.uuidString }) else { return }
        updated.references.append(ResearchReference(id: UUID(), kind: .capture,
                                                    resourceID: capture.id.uuidString, label: capture.name,
                                                    linkedAt: Date()))
        updated.updatedAt = Date()
        save(updated)
    }

    private func save(_ session: ResearchSession) {
        do { try store.save(session); reload(); message = nil }
        catch { message = error.localizedDescription }
    }

    private func export(_ session: ResearchSession) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = session.name + ".json"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do { try store.export(session, to: destination); message = "Session exported" }
        catch { message = error.localizedDescription }
    }

    private func reload() {
        do {
            sessions = try store.load()
            captures = try CaptureStore().load()
        }
        catch { message = error.localizedDescription }
    }
}
