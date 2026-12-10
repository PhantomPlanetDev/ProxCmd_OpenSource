import Darwin
import Foundation

enum BootloaderCheckError: LocalizedError {
    case serialUnavailable
    case serialInUse
    case wrongDevice
    case multipleDevices
    case commandFailed
    case responseAbsent
    case malformedResponse
    case notInBootloader

    var errorDescription: String? {
        switch self {
        case .serialUnavailable: "The PM5 serial device disappeared or could not be opened."
        case .serialInUse: "The PM5 serial device is in use by another process."
        case .wrongDevice: "A different USB device was found instead of the expected PM5."
        case .multipleDevices: "More than one matching PM5 USB device was found."
        case .commandFailed: "The read-only bootloader probe could not execute."
        case .responseAbsent: "The PM5 did not respond to the bootloader probe."
        case .malformedResponse: "The bootloader response was malformed."
        case .notInBootloader: "The connected PM5 is not in Boot Mode."
        }
    }
}

protocol BootloaderSerialExchanging: Sendable {
    nonisolated func deviceInfo(at address: String) throws -> Data
}

struct LocalBootloaderSerialExchange: BootloaderSerialExchanging {
    nonisolated func deviceInfo(at address: String) throws -> Data {
        let descriptor = open(address, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard descriptor >= 0 else {
            throw BootloaderCheckError.serialUnavailable
        }
        defer { close(descriptor) }
        var lock = flock(l_start: 0, l_len: 0, l_pid: getpid(), l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
        guard fcntl(descriptor, F_SETLK, &lock) == 0 else {
            throw BootloaderCheckError.serialInUse
        }
        var settings = termios()
        guard tcgetattr(descriptor, &settings) == 0 else {
            throw BootloaderCheckError.commandFailed
        }
        cfmakeraw(&settings)
        settings.c_cflag |= tcflag_t(CLOCAL | CREAD)
        withUnsafeMutableBytes(of: &settings.c_cc) { bytes in
            bytes[Int(VMIN)] = 0
            bytes[Int(VTIME)] = 0
        }
        guard cfsetspeed(&settings, speed_t(B115200)) == 0,
              tcsetattr(descriptor, TCSANOW, &settings) == 0 else {
            throw BootloaderCheckError.commandFailed
        }
        tcflush(descriptor, TCIOFLUSH)
        let request = [UInt8](repeating: 0, count: 544)
        var sent = 0
        let deadline = Date().addingTimeInterval(2)
        while sent < request.count && Date() < deadline {
            var descriptorSet = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&descriptorSet, 1, 100)
            if ready < 0 || descriptorSet.revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 {
                throw BootloaderCheckError.serialUnavailable
            }
            if ready == 0 { continue }
            let remaining = request.count - sent
            let count = request.withUnsafeBytes { bytes in
                write(descriptor, bytes.baseAddress!.advanced(by: sent), remaining)
            }
            if count > 0 { sent += count }
            else if count < 0 && errno != EAGAIN && errno != EINTR {
                throw BootloaderCheckError.commandFailed
            }
        }
        guard sent == request.count else { throw BootloaderCheckError.commandFailed }
        var response = [UInt8](repeating: 0, count: 544)
        var received = 0
        let responseDeadline = Date().addingTimeInterval(2)
        while received < response.count && Date() < responseDeadline {
            var descriptorSet = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptorSet, 1, 100)
            if ready < 0 || descriptorSet.revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 {
                throw BootloaderCheckError.serialUnavailable
            }
            if ready == 0 { continue }
            let remaining = response.count - received
            let count = response.withUnsafeMutableBytes { bytes in
                read(descriptor, bytes.baseAddress!.advanced(by: received), remaining)
            }
            if count > 0 { received += count }
            else if count == 0 { break }
            else if errno != EAGAIN && errno != EINTR {
                throw BootloaderCheckError.commandFailed
            }
        }
        guard received == response.count else {
            throw BootloaderCheckError.responseAbsent
        }
        return Data(response)
    }
}

struct BootloaderDeviceInfo {
    static func verify(_ response: Data) throws -> String {
        guard response.count == 544 else {
            throw BootloaderCheckError.malformedResponse
        }
        let command = response.prefix(8).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * $1.offset) }
        guard command == 0 else {
            throw BootloaderCheckError.malformedResponse
        }
        let flags = response.dropFirst(8).prefix(8).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * $1.offset) }
        guard flags & 0x04 != 0, flags & 0x01 != 0 else {
            throw BootloaderCheckError.notInBootloader
        }
        return "PM5 bootloader device-info verified (flags: \(String(flags, radix: 16)))."
    }
}

struct SerialBootloaderProbe: FirmwareBootloaderProbing {
    let exchange: any BootloaderSerialExchanging

    func verify(client: URL, endpoint: ConnectionEndpoint) async throws -> String {
        guard endpoint.transport == .usb,
              endpoint.address.hasPrefix("/dev/cu.usb") || endpoint.address.hasPrefix("/dev/tty.usb") else {
            throw FirmwareWorkflowError.gateNotSatisfied
        }
        let address = endpoint.address
        let exchange = exchange
        let response = try await Task.detached(priority: .userInitiated) {
            try exchange.deviceInfo(at: address)
        }.value
        return try BootloaderDeviceInfo.verify(response)
    }
}
