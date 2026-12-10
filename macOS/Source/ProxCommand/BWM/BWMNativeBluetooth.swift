import CoreBluetooth
import Foundation
import Observation

struct BWMPeripheral: Identifiable, Equatable {
    let id: UUID
    let name: String
    var rssi: Int? = nil

    var selectionLabel: String {
        name + " · " + String(id.uuidString.prefix(8)) + (rssi.map { " · \($0) dBm" } ?? "")
    }
}

@MainActor
@Observable
final class BWMNativeBluetooth: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private(set) var isScanning = false
    private(set) var peripherals: [BWMPeripheral] = []
    private(set) var message = "Bluetooth discovery starts when you choose Search."
    private var handshake = BWMBLEHandshake()
    var ready: Bool { handshake.phase == .ready }
    var onBytes: ((Data) -> Void)?
    var onFailure: ((String) -> Void)?
    private var central: CBCentralManager?
    private var known: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var scanRequested = false
    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var timeout: Task<Void, Never>?
    private var outgoing = BWMByteQueue()
    private var waitingForResponse = false
    private var writeType = CBCharacteristicWriteType.withResponse

    func search() {
        peripherals = []
        scanRequested = true
        isScanning = true
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        else { startScanIfPossible() }
    }

    func stopSearch() { isScanning = false; scanRequested = false; central?.stopScan() }

    func connect(_ id: UUID) async throws {
        guard central?.state == .poweredOn, let target = known[id] else {
            throw BWMError.unavailable("Search for the PM5 with Bluetooth enabled first.")
        }
        disconnect()
        stopSearch()
        handshake.connect()
        peripheral = target
        target.delegate = self
        message = "Connecting…"
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                connectContinuation = continuation
                central?.connect(target, options: nil)
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(20))
                    if !Task.isCancelled { self?.failed("Bluetooth connection timed out.") }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.disconnect() }
        }
    }

    func write(_ data: Data) throws {
        guard ready else { throw BWMError.unavailable("Bluetooth disconnected.") }
        try outgoing.append(data)
        drain()
    }

    private func drain() {
        guard ready, let peripheral, let characteristic else { return }
        let maximum = peripheral.maximumWriteValueLength(for: writeType)
        while let chunk = outgoing.next(maximum: maximum, ready: writeType == .withoutResponse ? peripheral.canSendWriteWithoutResponse : !waitingForResponse) {
            if writeType == .withResponse { waitingForResponse = true }
            peripheral.writeValue(chunk, for: characteristic, type: writeType)
        }
    }

    func disconnect() {
        timeout?.cancel()
        handshake.disconnect(cancelled: connectContinuation != nil)
        outgoing.clear()
        waitingForResponse = false
        characteristic = nil
        let pending = connectContinuation
        connectContinuation = nil
        pending?.resume(throwing: CancellationError())
        let old = peripheral
        peripheral = nil
        if let old { old.delegate = nil; central?.cancelPeripheralConnection(old) }
    }

    private func failed(_ message: String) {
        stopSearch()
        self.message = message
        let pending = connectContinuation
        connectContinuation = nil
        disconnect()
        pending?.resume(throwing: BWMError.unavailable(message))
        onFailure?(message)
    }

    private func startScanIfPossible() {
        guard central?.state == .poweredOn, scanRequested else { return }
        try? handshake.search(available: true, authorized: true)
        message = "Searching for PM5 BWM…"
        central?.scanForPeripherals(withServices: [CBUUID(string: BWMGATT.service)], options: nil)
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self else { return }
            stopSearch()
            message = peripherals.isEmpty ? "No PM5 BWM found." : "Select a PM5 BWM."
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: startScanIfPossible()
        case .unauthorized: failed("Bluetooth access denied. Allow ProxCmd_ in System Settings → Privacy & Security → Bluetooth.")
        case .poweredOff: failed("Bluetooth is off.")
        case .unsupported: failed("Bluetooth is unavailable on this Mac.")
        case .resetting: failed("Bluetooth is restarting. Search again.")
        case .unknown: message = "Checking Bluetooth…"
        @unknown default: failed("Bluetooth is unavailable.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard services.contains(CBUUID(string: BWMGATT.service)) else { return }
        known[peripheral.identifier] = peripheral
        let item = BWMPeripheral(id: peripheral.identifier, name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "PM5 BWM", rssi: RSSI.intValue == 127 ? nil : RSSI.intValue)
        peripherals.removeAll { $0.id == item.id }
        peripherals.append(item)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { central.cancelPeripheralConnection(peripheral); return }
        do { try handshake.connected() } catch { failed("Unexpected Bluetooth connection."); return }
        peripheral.discoverServices([CBUUID(string: BWMGATT.service)])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        failed("Could not connect to PM5 BWM.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        failed("PM5 Bluetooth connection closed. Reconnect to continue.")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: BWMGATT.service) }) else {
            failed("Official PM5 BWM service is missing."); return
        }
        peripheral.discoverCharacteristics([CBUUID(string: BWMGATT.characteristic)], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let value = service.characteristics?.first(where: { $0.uuid == CBUUID(string: BWMGATT.characteristic) }),
              (try? handshake.discovered(service: service.uuid.uuidString, characteristic: value.uuid.uuidString,
                                    notify: value.properties.contains(.notify), write: value.properties.contains(.write),
                                    withoutResponse: value.properties.contains(.writeWithoutResponse))) != nil else {
            failed("PM5 BWM data characteristic is missing or incompatible."); return
        }
        characteristic = value
        writeType = value.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.setNotifyValue(true, for: value)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, self.characteristic === characteristic else { return }
        guard error == nil, characteristic.isNotifying else { failed("PM5 BWM notifications could not be enabled."); return }
        timeout?.cancel()
        do { try handshake.notified(true) } catch { failed("Bluetooth notification state changed."); return }
        message = "Bluetooth byte stream ready."
        let pending = connectContinuation
        connectContinuation = nil
        pending?.resume()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, self.characteristic === characteristic else { return }
        guard error == nil, let data = characteristic.value else { failed("PM5 BWM receive failed."); return }
        onBytes?(data)
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if self.peripheral === peripheral { drain() }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, self.characteristic === characteristic else { return }
        guard error == nil else { failed("PM5 BWM write failed."); return }
        waitingForResponse = false
        drain()
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        if self.peripheral === peripheral { failed("PM5 BWM services changed. Reconnect.") }
    }
}
