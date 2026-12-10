import SwiftUI

struct TerminalSavedCommands: View {
    let metadata: IcemanCommandMetadata?
    let store: TerminalSnippetStore
    let select: (String) -> Void
    @State private var query = ""
    @State private var selected: IcemanCommandEntry?
    @State private var message: String?

    private var matches: [IcemanCommandEntry] {
        metadata?.suggestions(matching: query) ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search client commands", text: $query)
                .textFieldStyle(.roundedBorder)
                .onChange(of: query) { _, _ in selected = nil }
            if !query.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(matches, id: \.command) { entry in
                            Button {
                                selected = entry
                                select(entry.command)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.command).foregroundStyle(TerminalTheme.green)
                                    Text(entry.description).foregroundStyle(TerminalTheme.secondary).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 160)
                if matches.isEmpty { Text("No matching commands").foregroundStyle(TerminalTheme.secondary) }
            }
            if let selected {
                Text(selected.description).textSelection(.enabled)
                if let help = selected.humanHelp { Text(help).textSelection(.enabled) }
                if let raw = selected.rawHelp {
                    DisclosureGroup("Iceman Help") {
                        ScrollView { Text(raw).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                            .frame(maxHeight: 220)
                    }
                }
                if let usage = selected.usage { Text(usage).foregroundStyle(TerminalTheme.secondary).textSelection(.enabled) }
                HStack {
                    Button("Save Command") {
                        do {
                            try store.add(command: selected.command, metadata: metadata)
                            message = nil
                        } catch { message = error.localizedDescription }
                    }
                    Button("Use Command") { select(selected.command) }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(store.snippets) { snippet in
                        HStack(alignment: .top) {
                            Button { select(snippet.command) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(snippet.command).foregroundStyle(TerminalTheme.green)
                                    if let entry = metadata?.entry(for: snippet.command) {
                                        Text(entry.description).foregroundStyle(TerminalTheme.secondary).lineLimit(2)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button {
                                do { try store.remove(snippet.id); message = nil }
                                catch { message = error.localizedDescription }
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete " + snippet.command)
                        }
                    }
                }
            }
            .frame(maxHeight: 130)
            if let message { Text(message).foregroundStyle(TerminalTheme.orange) }
            if metadata == nil { Text("Client command list unavailable").foregroundStyle(TerminalTheme.orange) }
        }
    }
}
