import Foundation

enum FirmwareManagerTarget: String, CaseIterable, Identifiable {
    case pm5 = "PM5"
    case pm3 = "PM3"
    case pm3Easy = "PM3 Easy"
    case icopy = "iCopy-X"
    var id: String { rawValue }
    var family: PhysicalDeviceFamily {
        switch self {
        case .pm5: .proxmark5
        case .pm3: .proxmark3
        case .pm3Easy: .proxmark3Easy
        case .icopy: .iCopyX
        }
    }
    var title: String {
        switch self {
        case .pm5: "Proxmark5"
        case .pm3: "Proxmark3"
        case .pm3Easy: "Proxmark3 Easy 512 KB"
        case .icopy: "iCopy-X Open Source"
        }
    }
    var canPrepare: Bool { self == .pm5 }
    func following(_ family: PhysicalDeviceFamily?) -> Self {
        Self.allCases.first { $0.family == family } ?? self
    }
}
