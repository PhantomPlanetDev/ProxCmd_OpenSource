import SwiftUI
import AppKit

@main
struct ProxCommandApp: App {
    @NSApplicationDelegateAdaptor(ChargingTerminationDelegate.self) private var terminationDelegate
    @State private var connection = ConnectionModel(
        clientURL: ClientLocation.bundledURL,
        initialRoute: UserDefaults.standard.string(forKey: "selectedConnectionRoute")
            .flatMap(ConnectionClientRoute.init(rawValue:)),
        automaticallyConnect: AutomaticConnectionPolicy.allowsConnection(
            preference: UserDefaults.standard.object(forKey: "automaticallyConnectDevices") as? Bool ?? false),
        automaticallyDiscover: UserDefaults.standard.object(forKey: "automaticallyDiscoverDevices") as? Bool ?? true,
        transportPreferences: AutomaticConnectionPolicy.isAutomatedTestHost ? nil : .standard,
        pauseChargingOnUSB: UserDefaults.standard.object(forKey: "pauseChargingOnUSB") as? Bool ?? true
    )
    @State private var preferences = AppPreferences(defaults:
        ProcessInfo.processInfo.arguments.contains("--qa-fresh-preferences") ?
        UserDefaults(suiteName: "ProxCmdCommunityUITest-\(ProcessInfo.processInfo.processIdentifier)")! : .standard)
    @State private var library = CardLibrary()
    @State private var emulation = EmulationService()
    @State private var keys = KeysLibrary()
    @State private var keyVault = KeyVault()
    @State private var recovery = RecoveryService()
    @State private var security = SecurityService()
    @State private var deviceHistory = DeviceHistory()
    @State private var firmwareUpdate = FirmwareUpdateController()
    @State private var firmwareRestore = FirmwareRestoreModel()

    var body: some Scene {
        Window("ProxCmd_ Open Source", id: "main") {
            AppearanceRoot(preferences: preferences) {
            ContentView(connection: connection, preferences: preferences, library: library, emulation: emulation,
                        keys: keys, keyVault: keyVault, recovery: recovery, security: security,
                        deviceHistory: deviceHistory,
                        firmwareUpdate: firmwareUpdate, firmwareRestore: firmwareRestore)
                .onAppear {
                    terminationDelegate.connection = connection
                    connection.usbCharging.setEnabled(preferences.pauseChargingOnUSB)
                }
                .onChange(of: preferences.pauseChargingOnUSB) { _, value in connection.usbCharging.setEnabled(value) }
                .onDisappear { Task { await connection.disconnectIntentionally() } }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    connection.disconnect()
                }
            }
        }
        .defaultSize(width: 1100, height: 720)
        .commands { WorkspaceCommands() }
    }
}
