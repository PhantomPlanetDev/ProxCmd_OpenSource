enum EmulationState: Equatable {
    case idle
    case starting
    case active
    case stopping

    var displayName: String {
        switch self {
        case .idle: "Idle"
        case .starting: "Starting"
        case .active: "Active"
        case .stopping: "Stopping"
        }
    }
}
