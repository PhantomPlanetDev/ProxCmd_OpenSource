import SwiftUI

private struct WorkspaceNavigationKey: FocusedValueKey {
    typealias Value = (AppSection) -> Void
}

private struct WorkspaceSearchKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var workspaceNavigation: ((AppSection) -> Void)? {
        get { self[WorkspaceNavigationKey.self] }
        set { self[WorkspaceNavigationKey.self] = newValue }
    }

    var workspaceSearch: (() -> Void)? {
        get { self[WorkspaceSearchKey.self] }
        set { self[WorkspaceSearchKey.self] = newValue }
    }
}

struct WorkspaceCommands: Commands {
    @FocusedValue(\.workspaceNavigation) private var navigate
    @FocusedValue(\.workspaceSearch) private var search

    var body: some Commands {
        CommandMenu("Navigate") {
            Button("Home") { navigate?(.home) }.keyboardShortcut("1")
            Button("Scan") { navigate?(.scan) }.keyboardShortcut("2")
            Button("Library") { navigate?(.cards) }.keyboardShortcut("3")
            Button("Compare") { navigate?(.compare) }.keyboardShortcut("4")
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Current View") { search?() }
                .keyboardShortcut("f")
                .disabled(search == nil)
        }
    }
}
