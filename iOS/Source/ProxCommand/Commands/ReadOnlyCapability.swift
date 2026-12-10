enum PhysicalCardCapability {
    case identify
    case read
    case keyCheck
    case emulate
    case inspectT5577
    case t5577DiagnosticWrite
    case credentialWrite
    case backupRestore
    case destructiveModification

    var requiresWriteAccess: Bool {
        switch self {
        case .keyCheck, .t5577DiagnosticWrite, .credentialWrite, .backupRestore, .destructiveModification: true
        case .identify, .read, .emulate, .inspectT5577: false
        }
    }

    var isImplemented: Bool {
        self != .destructiveModification
    }
}

enum ReadOnlyCapability {
    static func hasRequiredAccess(_ capability: PhysicalCardCapability, readOnly: Bool) -> Bool {
        !capability.requiresWriteAccess || !readOnly
    }

    static func permits(_ capability: PhysicalCardCapability, readOnly: Bool) -> Bool {
        capability.isImplemented && hasRequiredAccess(capability, readOnly: readOnly)
    }

    static func permits(_ risk: CommandRisk, readOnly: Bool) -> Bool {
        risk == .readOnly || !readOnly
    }
}
