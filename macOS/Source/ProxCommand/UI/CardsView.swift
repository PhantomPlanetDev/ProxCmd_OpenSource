import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct CardsView: View {
    let library: CardLibrary
    let connection: ConnectionModel
    let emulation: EmulationService
    let keys: KeysLibrary
    var compareWithCard: ((UUID) -> Void)? = nil
    @State private var selectedCardID: UUID?
    @State private var formFactorFilter = FormFactorCatalog.all
    @State private var searchText = ""
    @State private var frequencyFilter: ScanFrequency?
    @State private var importingRecord = false
    @State private var importPreview: SavedCard?
    @State private var actionError: String?
    @State private var showsFilters = false
    @State private var showsInspector = false
    @State private var sortOrder = [KeyPathComparator(\SavedCard.name)]
    @FocusState private var searchFocused: Bool

    private var visibleCards: [SavedCard] {
        library.search(searchText, formFactor: formFactorFilter, frequency: frequencyFilter)
            .sorted(using: sortOrder)
    }

    private var selectedCard: SavedCard? { visibleCards.first { $0.id == selectedCardID } }
    private var filtered: Bool { formFactorFilter != FormFactorCatalog.all || frequencyFilter != nil }

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: MacPresentation.controlSpacing) {
                HStack(spacing: 12) {
                    TextField("Search Library", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .focused($searchFocused)
                        .frame(maxWidth: 320)
                    Spacer(minLength: 0)
                    Text("\(visibleCards.count) items").foregroundStyle(TerminalTheme.secondary)
                }
                if let error = actionError ?? library.errorMessage {
                    Text(error).foregroundStyle(TerminalTheme.orange)
                }
                if library.cards.isEmpty {
                    WorkspaceEmptyState(title: "No saved items", message: "Save a scan or import a record.",
                                        symbol: "creditcard")
                } else if visibleCards.isEmpty {
                    WorkspaceEmptyState(title: "No matching items", message: "Change your search or filters.",
                                        symbol: "magnifyingglass")
                } else {
                    VSplitView {
                        recordTable(width: geometry.size.width)
                            .frame(minHeight: 140, idealHeight: 210)
                        if let selectedCard {
                            SavedCardDetailView(card: selectedCard, library: library,
                                                connection: connection, emulation: emulation, keys: keys,
                                                compareWithCard: compareWithCard)
                                .frame(minHeight: 160)
                        } else {
                            WorkspaceEmptyState(title: "Select an item", message: "Select a record to inspect.",
                                                symbol: "creditcard")
                                .frame(minHeight: 160)
                        }
                    }
                }
            }
        }
        .font(MacPresentation.body)
        .focusedSceneValue(\.workspaceSearch, { searchFocused = true })
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button { importingRecord = true } label: { Label("Import Record", systemImage: "square.and.arrow.down") }
                Button { showsFilters.toggle() } label: {
                    Label("Filters", systemImage: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .popover(isPresented: $showsFilters) { filters }
                Button { showsInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                    .accessibilityIdentifier("libraryInspectorToggle")
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .inspector(isPresented: $showsInspector) {
            LibraryRecordInspector(card: selectedCard, library: library)
                .inspectorColumnWidth(min: 250, ideal: 280, max: 340)
        }
        .onAppear { library.reload(); selectFirstVisibleItemIfNeeded() }
        .onChange(of: formFactorFilter) { _, _ in selectFirstVisibleItemIfNeeded() }
        .onChange(of: searchText) { _, _ in selectFirstVisibleItemIfNeeded() }
        .onChange(of: frequencyFilter) { _, _ in selectFirstVisibleItemIfNeeded() }
        .onChange(of: library.formFactorFilters) { _, filters in
            if !filters.contains(formFactorFilter) { formFactorFilter = FormFactorCatalog.all }
            selectFirstVisibleItemIfNeeded()
        }
        .fileImporter(isPresented: $importingRecord, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                do { importPreview = try library.previewImport(from: url); actionError = nil }
                catch { actionError = error.localizedDescription }
            case .failure(let error): actionError = error.localizedDescription
            }
        }
        .sheet(item: $importPreview) { preview in
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeading("IMPORT LIBRARY RECORD")
                Text(preview.name)
                Text(preview.identity.technology)
                Text(preview.identity.identifier).textSelection(.enabled)
                Text("This export includes scan and read output. Attached dumps, captures and backups are not included.")
                    .foregroundStyle(TerminalTheme.secondary)
                HStack {
                    Button("Cancel") { importPreview = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Import") {
                        do { try library.importRecord(preview); importPreview = nil; actionError = nil }
                        catch { actionError = error.localizedDescription; importPreview = nil }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20).frame(width: 420).font(MacPresentation.body)
            .foregroundStyle(TerminalTheme.green).background(TerminalTheme.background)
        }
    }

    private func recordTable(width: CGFloat) -> some View {
        Table(visibleCards, selection: $selectedCardID, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { card in
                HStack(spacing: 6) {
                    Image(systemName: card.isFavorite ? "star.fill" : "creditcard")
                        .foregroundStyle(card.isFavorite ? TerminalTheme.orange : TerminalTheme.secondary)
                        .accessibilityLabel(card.isFavorite ? "Favorite" : "Saved card")
                    Text(card.name).lineLimit(1).help(card.name)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .width(min: 130, ideal: 200)
            if width > 640 {
                TableColumn("Technology", value: \.libraryTechnology)
                    .width(min: 100, ideal: 150)
            }
            TableColumn("Identifier", value: \.identity.identifier) { card in
                Text(card.identity.identifier).lineLimit(1).help(card.identity.identifier)
            }
            .width(min: 120, ideal: 210)
        }
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .background(TerminalTheme.surface)
        .contextMenu(forSelectionType: UUID.self) { identifiers in
            if let id = identifiers.first, let card = visibleCards.first(where: { $0.id == id }) {
                Button("Inspect Record") { selectedCardID = id; showsInspector = true }
                if let compareWithCard { Button("Compare with Card") { compareWithCard(id) } }
                Button(card.isFavorite ? "Remove Favorite" : "Add Favorite") {
                    do { try library.setFavorite(!card.isFavorite, for: id); actionError = nil }
                    catch { actionError = error.localizedDescription }
                }
                Button("Copy Identifier") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(card.identity.identifier, forType: .string)
                }
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeading("LIBRARY FILTERS")
            Picker("Frequency", selection: $frequencyFilter) {
                Text("All").tag(nil as ScanFrequency?)
                Text("HF").tag(ScanFrequency.hf as ScanFrequency?)
                Text("LF").tag(ScanFrequency.lf as ScanFrequency?)
            }
            Picker("Tag Type", selection: $formFactorFilter) {
                ForEach(library.formFactorFilters, id: \.self) { Text($0).tag($0) }
            }
            Button("Clear Filters") { frequencyFilter = nil; formFactorFilter = FormFactorCatalog.all }
                .disabled(!filtered)
        }
        .font(MacPresentation.body).padding(18).frame(width: 280)
    }

    private func selectFirstVisibleItemIfNeeded() {
        if !visibleCards.contains(where: { $0.id == selectedCardID }) { selectedCardID = visibleCards.first?.id }
    }
}

private extension SavedCard {
    var libraryTechnology: String { hidReadInformation?.technology ?? identity.technology }
}
