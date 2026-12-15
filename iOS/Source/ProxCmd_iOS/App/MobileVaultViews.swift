import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct MobileKeyVaultView: View {
    @Environment(MobileData.self) private var data
    @State private var dictionaries = true
    @State private var search = ""
    @State private var filter = "All"
    @State private var importing = false
    @State private var addingKey = false
    @State private var family = KeyFamily.iclass
    @State private var mode = IClassKeyCheckMode.standard
    @State private var deletingDictionary: KeyDictionary?
    var body: some View {
        List {
            MobilePageHeading(.keys)
            Group {
            Picker("Key Vault", selection: $dictionaries) { Text("Dictionaries").tag(true); Text("Saved Keys").tag(false) }.pickerStyle(.segmented)
            TextField("Search Key Vault", text: $search).mobileInput()
            Picker("Technology", selection: $filter) { Text("All").tag("All"); ForEach(KeyFamily.allCases) { Text($0.rawValue).tag($0.rawValue) } }
            if dictionaries {
                Picker("Import technology", selection: $family) { ForEach(KeyFamily.allCases) { Text($0.rawValue).tag($0) } }
                if family == .iclass { Picker("iCLASS mode", selection: $mode) { ForEach(IClassKeyCheckMode.allCases) { Text($0.title).tag($0) } } }
                Button("Import Dictionary") { importing = true }
                ForEach(data.dictionaries.filter { (filter == "All" || $0.family.rawValue == filter) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }) { dictionary in
                    VStack(alignment: .leading) {
                        Text(dictionary.name).font(.headline)
                        Text("\(dictionary.family.rawValue) · \(dictionary.keyCount) keys").font(.caption)
                        DisclosureGroup("Provenance") { Text(dictionary.origin.rawValue); Text(dictionary.sha256).font(.caption.monospaced()).textSelection(.enabled); if let source = dictionary.sourceURL { Text(source).font(.caption) } }
                        Toggle("Enabled", isOn: Binding(get: { dictionary.isEnabled }, set: { value in do { try data.dictionaryStore.setEnabled(value, for: dictionary.id); data.reload() } catch { data.error = error.localizedDescription } }))
                    }.swipeActions { if dictionary.canRemoveLocalCopy { Button("Delete", role: .destructive) { deletingDictionary = dictionary } } }
                }
            } else {
                Button("Add Saved Key") { addingKey = true }
                ForEach(data.vault.entries.filter { (filter == "All" || $0.technology.rawValue == filter) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }) { entry in NavigationLink(value: MobileNavigationDestination.key(entry.id)) { VStack(alignment: .leading) { Text(entry.name); Text(entry.technology.rawValue + " · Hidden").font(.caption) } } }
                if data.vault.entries.isEmpty { Text("No saved keys") }
            }
        } .modifier(MobilePanelRow())
}
        .scrollContentBackground(.hidden).contentMargins(.horizontal, 8, for: .scrollContent)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .data]) { result in
            do { let url = try result.get(); _ = try data.dictionaryStore.importUserDictionary(from: url, name: url.deletingPathExtension().lastPathComponent, family: family, iclassMode: family == .iclass ? mode : nil); data.reload() }
            catch { data.error = error.localizedDescription }
        }
        .sheet(isPresented: $addingKey) { MobileAddKeyView() }
        .confirmationDialog("Delete \(deletingDictionary?.name ?? "Dictionary")?", isPresented: Binding(get: { deletingDictionary != nil }, set: { if !$0 { deletingDictionary = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { do { if let deletingDictionary { try data.dictionaryStore.delete(deletingDictionary); data.reload() } } catch { data.error = error.localizedDescription }; deletingDictionary = nil }
            Button("Cancel", role: .cancel) { deletingDictionary = nil }
        } message: { Text("Only this imported local dictionary is removed. Library records are preserved.") }
    }
}

struct MobileAddKeyView: View {
    @Environment(MobileData.self) private var data
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var hex = ""
    @State private var family = KeyFamily.iclass
    @State private var role = KeyRole.other
    @State private var mode = IClassKeyCheckMode.standard
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form { Group { 
                TextField("Name", text: $name).mobileInput()
                Picker("Technology", selection: $family) { ForEach(KeyFamily.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Role", selection: $role) { ForEach(KeyRole.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                if family == .iclass { Picker("Mode", selection: $mode) { ForEach(IClassKeyCheckMode.allCases) { Text($0.title).tag($0) } } }
                SecureField("Key in hexadecimal", text: $hex).mobileInput().textInputAutocapitalization(.characters).autocorrectionDisabled()
                Text("The secret is kept in the device Keychain. Imported keys are unverified until a supported key check confirms them.").font(.caption)
                if let error { Text(error).foregroundStyle(Color("ThemeError")) }
            } .modifier(MobilePanelRow())
}.navigationTitle("Add Saved Key")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { hex = ""; dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { do { _ = try data.vault.add(name: name, hex: hex, technology: family, role: role, iclassMode: family == .iclass ? mode : nil); hex = ""; dismiss() } catch { self.error = error.localizedDescription } }.disabled(name.isEmpty || hex.isEmpty) }
            }
        }
    }
}

struct MobileKeyDetail: View {
    @Environment(MobileData.self) private var data
    @Environment(\.dismiss) private var dismiss
    let entry: KeyVaultEntry
    @State private var secret: String?
    @State private var deleting = false
    var body: some View {
        Form { Group { 
            LabeledContent("Technology", value: entry.technology.rawValue)
            LabeledContent("Role", value: entry.role.rawValue)
            LabeledContent("Status", value: entry.verified ? "Verified" : "Unverified")
            LabeledContent("Origin", value: entry.origin.rawValue)
            if let method = entry.recoveryMethod { LabeledContent("Method", value: method) }
            if let secret { Text(secret).font(.body.monospaced()).textSelection(.enabled); Button("Hide") { self.secret = nil } }
            else { Text("Hidden"); Button("Reveal") { do { secret = try data.vault.reveal(entry) } catch { data.error = error.localizedDescription } } }
            Button("Copy Key") { do { UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: try data.vault.reveal(entry)]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)]) } catch { data.error = error.localizedDescription } }
            Button("Delete Key", role: .destructive) { deleting = true }
        } .modifier(MobilePanelRow())
}.navigationTitle(entry.name)
        .onDisappear { secret = nil }
        .confirmationDialog("Delete \(entry.name)?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete", role: .destructive) { do { try data.vault.delete(entry); dismiss() } catch { data.error = error.localizedDescription } }; Button("Cancel", role: .cancel) { } }
    }
}

