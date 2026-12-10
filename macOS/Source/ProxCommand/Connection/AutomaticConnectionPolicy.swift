import Foundation

enum AutomaticConnectionPolicy {
    static var isAutomatedTestHost: Bool {
        ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("XCTest") || $0.hasPrefix("XCT") } ||
            Bundle.allBundles.contains { $0.bundleURL.pathExtension == "xctest" } ||
            NSClassFromString("XCTestCase") != nil
    }

    static func allowsConnection(preference: Bool, arguments: [String], automatedTestHost: Bool,
                                 environmentOverride: Bool = false) -> Bool {
        preference && !arguments.contains("--disable-auto-connect") &&
            !automatedTestHost && !environmentOverride
    }

    static func allowsConnection(preference: Bool) -> Bool {
        allowsConnection(preference: preference, arguments: ProcessInfo.processInfo.arguments,
                         automatedTestHost: isAutomatedTestHost,
                         environmentOverride: ProcessInfo.processInfo.environment["PROXCMD_DISABLE_AUTOCONNECT"] == "1")
    }

    static func allowsClientConnection(endpoint: ConnectionEndpoint, automatedTestHost: Bool,
                                       physicalUSBAddresses: [String]) -> Bool {
        !(automatedTestHost && endpoint.transport == .usb && physicalUSBAddresses.contains(endpoint.address))
    }
}
