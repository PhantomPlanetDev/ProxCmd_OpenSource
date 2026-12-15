import SwiftUI

struct MobileTerminalView: View {
    @Environment(MobileData.self) private var data
    @Environment(MobileReader.self) private var reader
    @Environment(\.mobileOcclusion) private var occlusion
    @Environment(\.mobilePane) private var pane
    @Environment(\.mobileInputFocus) private var editing
    @Binding var input: String
    @State private var search = ""
    @State private var catalog = false
    @State private var history = false
    private var running: Bool { reader.operation == "Terminal" }
    @State private var savedExpanded = false
    @State private var copied: UUID?
    @ScaledMetric(relativeTo: .body) private var textSize = 14.0
    private var output: String { running ? reader.commandOutput : data.terminalOutput }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let region = geometry.localRegion(occlusion)
            let tight = size.height < 230
            let narrow = size.width < 415
            let top = !region.isNull && region.minY <= 1 ? region.maxY : 0
            let leading = region.minX <= 1 ? region.width : 0
            let trailing = region.maxX >= size.width - 1 ? region.width : 0
            let clearWidth = size.width - leading - trailing
            let aboveCutout = !region.isNull && region.maxY >= size.height - 1 && clearWidth < 180 && region.minY >= 140
            let bottomCutout = !region.isNull && region.maxY >= size.height - 1 && !aboveCutout
            let short = size.height < 170 && clearWidth >= 330
            let compact = tight || bottomCutout || aboveCutout
            let rowWidth = (bottomCutout ? clearWidth : size.width) - (narrow ? 26 : 44)
            let inline = short && size.height < 125
            let showToggle = rowWidth >= (inline ? 710 : (short ? 510 : 450)) || (!compact && size.height >= 285)
            let toolbarHeight: CGFloat = short ? 0 : (compact ? 36 : 44)
            let besideCutout = bottomCutout || (top > 0 && size.height - top < 95)
            let fullToolbarWidth = aboveCutout || (top > 0 && !besideCutout && clearWidth < 155)
            let topPadding = max(tight ? 3 : 6, besideCutout ? 0 : top - (fullToolbarWidth ? 0 : toolbarHeight) + 3)
            VStack(spacing: tight ? 3 : 7) {
                if !short {
                    toolbar(width: (fullToolbarWidth ? size.width : clearWidth) - 20, compact: compact)
                        .padding(.leading, fullToolbarWidth ? 0 : leading)
                        .padding(.trailing, fullToolbarWidth ? 0 : trailing)
                }
                VStack(spacing: tight ? 2 : 5) {
                    if size.width >= 320 && size.height - topPadding > 280 && !compact {
                        Text("ProxCmd_ Terminal — " + MobileClientIdentity.terminalDisplay)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("terminal.identity")
                        terminalRule
                    }
                    outputViewport
                        .padding(.leading, besideCutout ? leading : 0)
                        .padding(.trailing, besideCutout ? trailing : 0)
                        .layoutPriority(-1)
                    terminalRule
                    HStack(spacing: 6) {
                        if !inline && clearWidth > 345 {
                            Text("ProxCmd_ >").foregroundStyle(Color("ThemeOrange")).fixedSize()
                        }
                        commandField
                        Button { run() } label: {
                            Text("Run").frame(minWidth: 32, minHeight: tight ? 36 : 44).contentShape(Rectangle())
                        }
                        .buttonStyle(MobileTerminalHeaderButtonStyle(compact: tight))
                        .disabled(reader.operation != nil || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if inline {
                            compactCommands
                            outputButtons(width: rowWidth - 200, compact: true, showToggle: showToggle)
                        }
                    }
                    .frame(height: tight ? 36 : 44)
                    .padding(.leading, besideCutout ? leading : 0)
                    .padding(.trailing, besideCutout ? trailing : 0)
                    if !inline {
                        terminalRule
                        HStack(spacing: 8) {
                            if short { compactCommands }
                            outputButtons(width: rowWidth - (short ? 60 : 0), compact: compact, showToggle: showToggle)
                        }
                        .padding(.leading, besideCutout ? leading : 0)
                        .padding(.trailing, besideCutout ? trailing : 0)
                    }
                    if savedExpanded {
                        let controls: CGFloat = showToggle ? 42 : 88
                        let savedHeight = controls + min(150, CGFloat(data.snippets.snippets.count) * 64)
                        savedCommands(showToggle: !showToggle)
                            .frame(maxHeight: min(savedHeight, max(34, size.height - (compact ? 134 : (rowWidth < 450 ? 226 : 190)))))
                            .padding(.leading, besideCutout ? leading : 0)
                            .padding(.trailing, besideCutout ? trailing : 0)
                    }
                }
                .padding(.horizontal, narrow ? 5 : 10)
                .padding(.vertical, tight ? 3 : 9)
                .background(Color("ThemeTerminalBackground"))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color("ThemeBorder")).allowsHitTesting(false))
            }
            .font(.system(size: min(textSize, 19), design: .monospaced))
            .padding(.horizontal, narrow ? 8 : 12)
            .padding(.top, topPadding)
            .padding(.bottom, (tight ? 6 : 12) + (aboveCutout ? region.height : 0))
            .frame(width: size.width, height: size.height, alignment: .bottom)
        }
        .sheet(isPresented: $catalog) {
            NavigationStack {
                List { Group {
                    ForEach(MobileCommandBrowser.results(query: search, metadata: data.commandMetadata), id: \.command) { entry in
                        Button { input = entry.command; catalog = false } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(entry.command).font(.body.monospaced())
                                Text(entry.humanHelp ?? entry.description).font(.caption).foregroundStyle(Color("ThemeSecondary"))
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.accessibilityIdentifier("command.result." + entry.command)
                    }
                }.modifier(MobilePanelRow())
                }.scrollContentBackground(.hidden).contentMargins(.horizontal, 8, for: .scrollContent).background(Color("ThemeBackground")).searchable(text: $search, prompt: "Search commands and help").navigationTitle("Commands").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { catalog = false } } }
            }
        }
        .sheet(isPresented: $history) { NavigationStack { List(Array(data.terminalHistory.enumerated()), id: \.offset) { _, command in Group { Button(command) { input = command; history = false } }.modifier(MobilePanelRow())
        }.scrollContentBackground(.hidden).contentMargins(.horizontal, 8, for: .scrollContent).background(Color("ThemeBackground")).navigationTitle("History").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { history = false } } } } }
    }

    private var outputViewport: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                Text(output).font(.system(size: min(textSize, 20), design: .monospaced))
                    .textSelection(.enabled).fixedSize()
                    .padding(.vertical, 4).id("output")
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.never)
            .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .background(Color("ThemeTerminalBackground"))
            .clipped()
            .accessibilityIdentifier("terminal.output")
            .overlay(alignment: .topTrailing) {
                if copied != nil {
                    Text("Copied").font(.caption.bold()).padding(5).background(Color("ThemeSurface"))
                        .accessibilityIdentifier("terminal.copied")
                }
            }
            .onChange(of: running) { _, active in
                if !active { proxy.scrollTo("output", anchor: .bottomLeading) }
            }
            .task(id: copied) {
                guard copied != nil else { return }
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { copied = nil }
            }
        }
    }

    private func toolbar(width: CGFloat, compact: Bool) -> some View {
        HStack(spacing: 4) {
            if width >= (isEditing ? 340 : 280) {
                Text("TERMINAL").font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color("ThemeOrange")).accessibilityIdentifier("page.heading")
            }
            Spacer(minLength: 0)
            if width >= (isEditing ? 215 : 156) {
                historyButton
                commandsButton
                clearButton
            } else {
                compactCommands
            }
            if isEditing && width >= 215 {
                Button("Done") { editing?.wrappedValue = nil }
                    .buttonStyle(MobileTerminalHeaderButtonStyle(compact: true))
                    .accessibilityIdentifier("terminal.dismiss")
            }
        }
        .frame(height: compact ? 36 : 44)
    }

    private var isEditing: Bool { editing?.wrappedValue?.pane == pane }

    private var compactCommands: some View {
        Menu {
            Button("History") { history = true }.disabled(data.terminalHistory.isEmpty)
            Button("Commands") { search = ""; catalog = true }
            Button("Clear Output", action: clearOutput).disabled(running || data.terminalOutput.isEmpty)
            if isEditing { Button("Hide Keyboard") { editing?.wrappedValue = nil } }
        } label: {
            Text("Cmd").font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 7).frame(minHeight: 30)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color("ThemeBorder")))
        }.accessibilityIdentifier("terminal.compactCommands")
    }

    private var historyButton: some View {
        Button { history = true } label: { Text("Hist").fixedSize() }
            .buttonStyle(MobileTerminalHeaderButtonStyle(compact: true))
            .disabled(data.terminalHistory.isEmpty)
            .accessibilityLabel("History").accessibilityIdentifier("terminal.history")
    }

    private var commandsButton: some View {
        Button { search = ""; catalog = true } label: { Text("Cmd").fixedSize() }
            .buttonStyle(MobileTerminalHeaderButtonStyle(compact: true))
            .accessibilityLabel("Commands").accessibilityIdentifier("terminal.commands")
    }

    private func clearOutput() {
        do { try data.clearTerminalOutput() } catch { data.error = error.localizedDescription }
    }

    private var clearButton: some View {
        Button(action: clearOutput) { Text("Clear").fixedSize() }
            .buttonStyle(MobileTerminalHeaderButtonStyle(compact: true))
            .disabled(running || data.terminalOutput.isEmpty)
            .accessibilityLabel("Clear Output").accessibilityIdentifier("terminal.clearOutput")
    }

    private func copyOutput() {
        UIPasteboard.general.string = output
        copied = UUID()
    }

    private func outputButtons(width: CGFloat, compact: Bool, showToggle: Bool) -> some View {
        let wrap = width < 245
        return VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 8) {
                Button { savedExpanded.toggle() } label: {
                    outputLabel(wrap ? "Saved\nCommands" : "Saved Commands")
                }
                .accessibilityLabel("Saved Commands")
                .accessibilityValue(savedExpanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("terminal.savedCommands")
                Button(action: copyOutput) {
                    outputLabel(wrap ? "Copy\nOutput" : "Copy Output")
                }
                .disabled(output.isEmpty)
                .accessibilityLabel("Copy Output")
                .accessibilityIdentifier("terminal.copy")
                Spacer(minLength: 0)
                if width >= 450 && showToggle { autoCopy(compact: compact) }
            }
            .buttonStyle(MobileTerminalHeaderButtonStyle(compact: compact || wrap))
            if width < 450 && showToggle { autoCopy(compact: true) }
        }
    }

    private func outputLabel(_ title: String) -> some View {
        Text(title).font(.caption).lineLimit(2).minimumScaleFactor(0.8)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    private func autoCopy(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Text("Auto-copy output").font(.system(size: 13, design: .monospaced))
                .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.trailing)
            Toggle("Auto-copy output", isOn: Binding(
                get: { data.preferences.autoCopy }, set: { data.preferences.autoCopy = $0 }
            )).labelsHidden().accessibilityIdentifier("terminal.autoCopy")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .frame(minHeight: compact ? 36 : 44)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color("ThemeBorder")))
    }

    @Environment(\.displayScale) private var displayScale
    @State private var selection: TextSelection?

    private var terminalRule: some View {
        Color("ThemeGreen").frame(height: 1 / displayScale)
    }

    private var commandField: some View {
        let fontSize = min(textSize, 19)
        let range = selection?.indices
        let prefix: String? = {
            guard isEditing, case .selection(let selected) = range else { return input }
            guard selected.isEmpty else { return nil }
            return String(input.prefix(upTo: selected.lowerBound))
        }()
        return TextField("Type a command", text: $input, selection: $selection)
            .textFieldStyle(.plain)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .mobileInput()
            .onSubmit { run() }
            .tint(prefix == nil ? Color("ThemeOrange") : .clear)
            .padding(.trailing, fontSize * 0.65)
            .frame(minWidth: 32, maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .leading) {
                if let prefix, isEditing || !input.isEmpty {
                    HStack(spacing: 0) {
                        Text(verbatim: prefix).lineLimit(1).hidden()
                        TimelineView(.periodic(from: .now, by: 0.55)) { tick in
                            Rectangle().fill(Color("ThemeOrange"))
                                .frame(width: fontSize * 0.6, height: 3)
                                .offset(y: fontSize * 0.46)
                                .opacity(Int(tick.date.timeIntervalSinceReferenceDate / 0.55).isMultiple(of: 2) ? 1 : 0)
                        }
                    }
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }

    private func savedCommands(showToggle: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(data.snippets.snippets) { snippet in
                    HStack(alignment: .top, spacing: 4) {
                        Button { input = snippet.command } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(snippet.command)
                                Text(data.commandMetadata?.entry(for: snippet.command)?.description ?? "Help unavailable")
                                    .font(.caption).foregroundStyle(Color("ThemeSecondary"))
                            }
                        }.accessibilityIdentifier("saved.command." + snippet.command)
                        Spacer(minLength: 0)
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            do { try data.snippets.remove(snippet.id) } catch { data.error = error.localizedDescription }
                        }.labelStyle(.iconOnly)
                    }
                }
                savePrompt
                if showToggle { autoCopy(compact: true) }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    private var savePrompt: some View {
        Button {
            do { try data.snippets.add(command: input, metadata: data.commandMetadata) }
            catch { data.error = error.localizedDescription }
        } label: {
            Text("Save Prompt").frame(minHeight: 30).contentShape(Rectangle())
        }
        .buttonStyle(MobileTerminalHeaderButtonStyle(compact: true))
        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func run() {
        guard !running, !data.readOnly else { return }
        do {
            let command = try MobileTerminalInput.prepare(input)
            data.recordTerminalCommand(command)
            input = ""
            Task {
                do {
                    let result = try await reader.run(command, readOnly: data.readOnly, label: "Terminal")
                    data.finishTerminal(command: command, result: result)
                } catch { data.terminalOutput = error.localizedDescription }
            }
        } catch { data.error = error.localizedDescription }
    }
}
