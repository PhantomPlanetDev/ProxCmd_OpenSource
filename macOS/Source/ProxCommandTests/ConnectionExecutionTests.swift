import Testing
@testable import ProxCommand

struct ConnectionExecutionTests {
    @Test @MainActor func terminalCompletionMarkerDoesNotQueueKeyboardInputDuringCardRead() {
        let input = ClientProcess.commandInput("hf iclass dump --ns", marker: "terminal-marker", inlineCompletion: true)
        #expect(input == "hf iclass dump --ns;rem terminal-marker\n")
        #expect(!input.contains("\nrem "))
    }

    @Test func collapsesMacSerialAliasesWithoutCollapsingDifferentDevices() {
        let ports = SerialPorts.available(in: [
            "tty.usbmodem2101",
            "cu.Bluetooth-Incoming-Port",
            "cu.usbmodem2101",
            "tty.debug-console",
            "cu.usbserial-01",
            "tty.usbserial-01"
        ])
        #expect(ports == [
            "/dev/cu.usbmodem2101",
            "/dev/cu.usbserial-01"
        ])
        #expect(SerialPorts.deviceIdentifier(for: ports[0]) == "usbmodem2101")
        #expect(SerialPorts.deviceIdentifier(for: ports[1]) == "usbserial-01")
        #expect(SerialPorts.preferredAddress(in: ["/dev/tty.usbmodem2101", ports[0]]) == ports[0])
        #expect(SerialPorts.available(in: ["tty.usbmodem9"]) == ["/dev/tty.usbmodem9"])
    }
}
