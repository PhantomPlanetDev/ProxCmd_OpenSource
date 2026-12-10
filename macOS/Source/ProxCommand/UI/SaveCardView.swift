import SwiftUI

struct SaveCardView: View {
    let technology: String
    let identifier: String
    let identifierLabel: String
    let formFactorChoices: [String]
    let saveCard: (String, String, String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var formFactor = ""
    @State private var customFormFactor = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SAVE TO LIBRARY").fontWeight(.semibold)
            VStack(alignment: .leading, spacing: 5) {
                Text("NAME").foregroundStyle(TerminalTheme.secondary)
                TextField("Card name", text: $name)
                    .textFieldStyle(.plain)
                    .padding(8)
                    .background(TerminalTheme.background)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(TerminalTheme.border) }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("TAG TYPE").foregroundStyle(TerminalTheme.secondary)
                Picker("Tag Type", selection: $formFactor) {
                    Text("Select…").tag("")
                    ForEach(formFactorChoices, id: \.self) { choice in
                        Text(choice).tag(choice)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if formFactor == FormFactorCatalog.other {
                VStack(alignment: .leading, spacing: 5) {
                    Text("CUSTOM TAG TYPE").foregroundStyle(TerminalTheme.secondary)
                    TextField("Wristband", text: $customFormFactor)
                        .textFieldStyle(.plain)
                        .padding(8)
                        .background(TerminalTheme.background)
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(TerminalTheme.border) }
                }
            }
            field("Detected", technology)
            field(identifierLabel, identifier)
            if let errorMessage {
                Text(errorMessage).foregroundStyle(TerminalTheme.orange)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    do {
                        try saveCard(name, formFactor, customFormFactor)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(TerminalButtonStyle(accented: true))
                .disabled(!canSave)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(TerminalTheme.green)
        .tint(TerminalTheme.green)
        .padding(18)
        .frame(width: 390)
        .background(TerminalTheme.surface)
    }

    private var canSave: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !formFactor.isEmpty else { return false }
        return formFactor != FormFactorCatalog.other ||
            !customFormFactor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private func field(_ name: String, _ value: String?) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 4) {
                Text(name.uppercased()).foregroundStyle(TerminalTheme.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }
}
