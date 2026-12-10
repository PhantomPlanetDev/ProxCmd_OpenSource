import SwiftUI

struct AddSavedKeyView: View {
    let vault: KeyVault
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var keyHex = ""
    @State private var family = KeyFamily.iclass
    @State private var role = KeyRole.other
    @State private var mode = IClassKeyCheckMode.standard
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Saved Key").font(.headline)
            TextField("Name", text: $name)
            Picker("Technology", selection: $family) {
                ForEach(KeyFamily.allCases) { Text($0.rawValue).tag($0) }
            }
            Picker("Role", selection: $role) {
                ForEach(KeyResourcePresentation.roles(for: family), id: \.self) { Text($0.rawValue).tag($0) }
            }
            if family == .iclass {
                Picker("Key type", selection: $mode) {
                    ForEach(IClassKeyCheckMode.allCases) { Text($0.title).tag($0) }
                }
            }
            SecureField("Key value (hex)", text: $keyHex)
            Text(KeyResourcePresentation.keySize(family)).foregroundStyle(TerminalTheme.secondary)
            if let errorMessage { Text(errorMessage).foregroundStyle(TerminalTheme.orange) }
            HStack {
                Button("Cancel", role: .cancel) { keyHex = ""; dismiss() }
                Spacer()
                Button("Save Key") {
                    do {
                        _ = try vault.add(name: name, hex: keyHex, technology: family, role: role,
                                          iclassMode: family == .iclass ? mode : nil)
                        keyHex = ""
                        dismiss()
                    } catch { errorMessage = error.localizedDescription }
                }
                .buttonStyle(TerminalButtonStyle(accented: true))
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || keyHex.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onChange(of: family) { _, _ in role = .other; keyHex = "" }
        .onDisappear { keyHex = "" }
    }
}
