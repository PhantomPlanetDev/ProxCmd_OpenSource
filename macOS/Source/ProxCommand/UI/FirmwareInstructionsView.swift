import SwiftUI

struct FirmwareInstructionsButton: View {
    let instructions: FirmwareInstructions
    var label = "Instructions"
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: { Label(label, systemImage: "info.circle") }
            .accessibilityLabel(instructions.title + " instructions")
            .sheet(isPresented: $showing) { FirmwareInstructionsView(instructions: instructions) }
    }
}

struct FirmwareInstructionsView: View {
    let instructions: FirmwareInstructions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(instructions.title).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(instructions.purpose)
                    section("Before You Start", instructions.before)
                    section("Required Connection", [instructions.connection])
                    section("What You Need To Do", instructions.physical)
                    section(instructions.action == "Instructions only" ? "Official Setup Sequence" : "What ProxCmd_ Will Do", instructions.steps)
                    section("After The Update", [instructions.reconnect, instructions.verification])
                    section("If Something Goes Wrong", instructions.troubleshooting)
                    Text("Official Instructions").fontWeight(.semibold)
                    ForEach(instructions.sources) { source in
                        Link("View Official Instructions ↗ · " + source.title, destination: source.url)
                            .accessibilityLabel("Open official " + source.title)
                        Text("Reviewed " + source.reviewed + " · " + String(source.revision.prefix(9)))
                            .foregroundStyle(TerminalTheme.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(24).frame(width: 600, height: 580)
        .foregroundStyle(TerminalTheme.green).background(TerminalTheme.background)
    }

    @ViewBuilder private func section(_ title: String, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).fontWeight(.semibold)
                ForEach(lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}
