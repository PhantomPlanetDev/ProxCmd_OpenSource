import AppKit

@MainActor
final class ChargingTerminationDelegate: NSObject, NSApplicationDelegate {
    weak var connection: ConnectionModel?
    private var pending = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let connection, connection.usbCharging.restoreNeeded || connection.usbCharging.working || connection.intentionalDisconnecting else {
            return .terminateNow
        }
        guard !pending else { return .terminateLater }
        pending = true
        Task {
            await connection.disconnectIntentionally()
            finish(sender)
        }
        Task {
            try? await Task.sleep(for: .seconds(12))
            guard pending else { return }
            connection.disconnect()
            finish(sender)
        }
        return .terminateLater
    }

    private func finish(_ sender: NSApplication) {
        guard pending else { return }
        pending = false
        sender.reply(toApplicationShouldTerminate: true)
    }
}
