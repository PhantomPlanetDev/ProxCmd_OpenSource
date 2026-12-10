import SwiftUI
import AppKit

struct TerminalView: View {
    let connection: ConnectionModel
    let history: TerminalHistory
    @Bindable var preferences: AppPreferences
    @State private var input = ""
    @State private var message: String?
    @State private var searchVisible = false
    @State private var searchQuery = ""
    @State private var snippetsVisible = false
    @State private var snippets = TerminalSnippetStore()
    @FocusState private var inputFocused: Bool
    @FocusState private var searchFocused: Bool

    private var rawOutput: String { connection.terminalPaneOutput }
    private var commandMetadata: IcemanCommandMetadata? {
        let route = connection.activeRoute ?? connection.selectedRoute ?? .proxmark5
        return IcemanCommandMetadata.bundled(for: route)
    }
    private var displayedOutput: String {
        connection.displayedTerminalOutput(showTimestamps: preferences.showTerminalTimestamps)
    }

    private var matchingCommands: [String] {
        let saved = history.search(searchQuery)
        let catalog = commandMetadata?.suggestions(matching: searchQuery).map(\.command) ??
            DeviceCommand.allCases.map(\.pm5Command).filter {
                searchQuery.isEmpty || $0.localizedCaseInsensitiveContains(searchQuery)
            }
        return Array((saved + catalog).uniqued().prefix(12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ProxCmd_ Terminal — " + connection.clientIdentityDisplay)
                    .font(MacPresentation.heading)
                    .lineLimit(2)
                    .textSelection(.enabled)
                Spacer(minLength: 0)

            }
            Rectangle().fill(TerminalTheme.green).frame(height: 1)
            if connection.clientIdentityMismatch {
                Text("The running Iceman client does not match the verified bundled client package.")
                    .foregroundStyle(TerminalTheme.orange)
            }
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView([.vertical, .horizontal]) {
                        Text(displayedOutput)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: geometry.size.width, minHeight: geometry.size.height,
                                   alignment: .topLeading)
                            .id("terminal-output")
                            .contextMenu {
                                Button("Copy Output") { copy(rawOutput) }.disabled(rawOutput.isEmpty)
                                Button("Save Session") { saveSession() }.disabled(rawOutput.isEmpty)
                                Button("Export Raw Log") { exportRawLog() }.disabled(rawOutput.isEmpty)
                            }
                    }
                    .onChange(of: connection.terminalCompletionCount) { _, _ in
                        Task { @MainActor in
                            await Task.yield()
                            proxy.scrollTo("terminal-output", anchor: .bottomLeading)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(TerminalTheme.border).frame(height: 1)
            HStack(spacing: 10) {
                Text("ProxCmd_ >")
                    .foregroundStyle(TerminalTheme.orange)
                TextField("Type a command", text: $input)
                    .textFieldStyle(.plain)
                    .focused($inputFocused)
                    .onSubmit(submit)
                    .onKeyPress(.upArrow) {
                        input = history.previous(current: input)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        input = history.next()
                        return .handled
                    }
                    .onKeyPress(keys: ["c"]) { event in
                        guard event.modifiers.contains(.control) else { return .ignored }
                        if !connection.interruptTerminal() { message = "No interruptible command is running." }
                        return .handled
                    }
                    .onKeyPress(keys: ["r"]) { event in
                        guard event.modifiers.contains(.control) else { return .ignored }
                        searchVisible = true
                        return .handled
                    }
                Button("Run", action: submit)
                    .disabled(!connection.canUseTerminal || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .font(.system(size: 12, design: .monospaced))
            if connection.status == .connected && connection.operationProfile?.permits(.terminal) != true {
                Text("Terminal is not supported for this reader. Use the available Scan actions.")
                    .foregroundStyle(TerminalTheme.secondary)
            }
            if searchVisible {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Search history and client commands", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .focused($searchFocused)
                        .onExitCommand { searchVisible = false; inputFocused = true }
                    ScrollView {
                        ForEach(matchingCommands, id: \.self) { command in
                            Button {
                                input = command
                                searchVisible = false
                                inputFocused = true
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(command)
                                    if let description = commandMetadata?.entries[command]?.description {
                                        Text(description).foregroundStyle(TerminalTheme.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contextMenu {
                                Button("Use Command") { input = command; searchVisible = false; inputFocused = true }
                                Button("Copy Command") { copy(command) }
                            }
                        }
                    }
                    .frame(maxHeight: 140)
                }
            }
            HStack {
                Button { snippetsVisible.toggle() } label: {
                    Text("Saved Commands")
                }.buttonStyle(.plain)
                Spacer(minLength: 12)
                Toggle("Auto-copy command + output", isOn: $preferences.autoCopyTerminalOutput)
                    .toggleStyle(.checkbox)
                    .help("Copies completed command and output.")
            }
            if snippetsVisible {
                TerminalSavedCommands(metadata: commandMetadata, store: snippets) { command in
                    input = command
                    inputFocused = true
                }
            }
            if let message {
                Text(message)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(TerminalTheme.orange)
            }
            if let error = connection.errorMessage {
                Text(error)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(TerminalTheme.orange)
                    .textSelection(.enabled)
            }
        }
        .padding(MacPresentation.panelPadding)
        .background(TerminalTheme.terminalBackground)
        .overlay { RoundedRectangle(cornerRadius: MacPresentation.cornerRadius).strokeBorder(TerminalTheme.border) }
        .focusedSceneValue(\.workspaceSearch, { searchVisible = true; searchFocused = true })
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button("History") { searchVisible.toggle(); searchFocused = searchVisible }
                Menu("Actions") {
                    Button("Copy Selection") { NSApp.sendAction(NSSelectorFromString("copy:"), to: nil, from: nil) }
                    Button("Copy Command + Output") { copyLastCommand() }
                        .disabled(connection.lastTerminalCommand.isEmpty)
                    Button("Save Session") { saveSession() }
                        .disabled(rawOutput.isEmpty)
                    Button("Export Raw Log") { exportRawLog() }
                        .disabled(rawOutput.isEmpty)
                    Divider()
                    Button("Clear Terminal") { connection.clearOutput() }
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func submit() {
        do {
            let command = try TerminalCommandPolicy.validate(input, readOnly: connection.readOnlyMode)
            try connection.executeTerminal(command)
            history.record(command)
            input = ""
            message = nil
            inputFocused = true
        } catch {
            message = error.localizedDescription
        }
    }

    private func copyLastCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(connection.lastTerminalTranscript,
                                       forType: .string)
    }

    private func saveSession() {
        do {
            let url = try TerminalLogStore().save(rawOutput)
            message = "Saved \(url.lastPathComponent)"
        } catch { message = error.localizedDescription }
    }

    private func exportRawLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "proxcommand-terminal.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try TerminalLogStore().export(rawOutput, to: url)
            message = "Exported \(url.lastPathComponent)"
        } catch { message = error.localizedDescription }
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
