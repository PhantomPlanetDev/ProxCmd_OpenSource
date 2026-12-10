import Foundation
import Observation

enum DeviceActivityKind: String, Codable {
    case connected
    case hfScan
    case lfScan
    case readCard

    var title: String {
        switch self {
        case .connected: "Connected"
        case .hfScan: "HF Scan"
        case .lfScan: "LF Scan"
        case .readCard: "Read Card"
        }
    }
}

struct DeviceActivity: Codable, Identifiable {
    let id: UUID
    let deviceID: String
    let kind: DeviceActivityKind
    let date: Date
    var deviceName: String? = nil
    var deviceFamily: PhysicalDeviceFamily? = nil
}

struct SavedDevice: Codable, Identifiable {
    let id: String
    let model: String
    var displayName: String
    let firstSeen: Date
    var lastSeen: Date
    var connectionCount: Int
    var scanCount: Int
    var readCount: Int
    var family: PhysicalDeviceFamily? = nil
}

struct DeviceFamilyTotals: Codable {
    var connections = 0
    var scans = 0
    var reads = 0

    mutating func record(_ kind: DeviceActivityKind) {
        switch kind {
        case .connected: connections += 1
        case .hfScan, .lfScan: scans += 1
        case .readCard: reads += 1
        }
    }
}

struct DeviceHistoryDocument: Codable {
    var devices: [SavedDevice]
    var activities: [DeviceActivity]
    var unidentifiedScans: Int? = nil
    var unidentifiedReads: Int? = nil
    var familyTotals: [PhysicalDeviceFamily: DeviceFamilyTotals]? = nil
}

struct DeviceDashboard {
    let scans: Int
    let reads: Int
    let hfScans: Int
    let lfScans: Int
    let recentActivity: [DeviceActivity]
}

enum HomeStatsSelection: Hashable {
    case all
    case family(PhysicalDeviceFamily)
    case device(String)
}

@MainActor
@Observable
final class DeviceHistory {
    private(set) var devices: [SavedDevice] = []
    private(set) var activities: [DeviceActivity] = []
    private var unidentifiedScans = 0
    private var unidentifiedReads = 0
    private var familyTotals: [PhysicalDeviceFamily: DeviceFamilyTotals] = [:]
    private let file: URL
    private let now: () -> Date

    convenience init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ProxCmdCommunity/Device Profiles")
        self.init(file: root.appending(path: "devices.json"))
    }

    init(file: URL, now: @escaping () -> Date = Date.init) {
        self.file = file
        self.now = now
        if let data = try? Data(contentsOf: file),
           let document = try? JSONDecoder().decode(DeviceHistoryDocument.self, from: data) {
            activities = document.activities
            devices = document.devices.map { device in
                var identified = device
                if identified.family == nil {
                    let families = Set(activities.filter { $0.deviceID == device.id }.compactMap(\.deviceFamily))
                    if families.count == 1 { identified.family = families.first }
                }
                return identified
            }
            unidentifiedScans = document.unidentifiedScans ?? 0
            unidentifiedReads = document.unidentifiedReads ?? 0
            if let savedTotals = document.familyTotals {
                familyTotals = savedTotals
            } else {
                for device in devices {
                    guard let family = device.family else { continue }
                    familyTotals[family, default: DeviceFamilyTotals()].connections += device.connectionCount
                    familyTotals[family, default: DeviceFamilyTotals()].scans += device.scanCount
                    familyTotals[family, default: DeviceFamilyTotals()].reads += device.readCount
                }
                for activity in activities where activity.deviceID.hasPrefix("unidentified:") {
                    guard let family = activity.deviceFamily else { continue }
                    familyTotals[family, default: DeviceFamilyTotals()].record(activity.kind)
                }
            }
        }
    }

    var availableFamilies: [PhysicalDeviceFamily] {
        [.proxmark5, .iCopyX, .proxmark3, .icsDecoder]
            .filter { familyTotals[$0] != nil || ($0 == .proxmark3 && familyTotals[.proxmark3Easy] != nil) }
    }

    func deviceIDs(for family: PhysicalDeviceFamily) -> [String] {
        devices.filter { $0.family?.normalOperationFamily == family }.map(\.id)
    }

    func device(for profile: DeviceProfile) -> SavedDevice? {
        guard let identifier = profile.hardware.uniqueIdentifier else { return nil }
        return devices.first { $0.id == identifier }
    }

    func dashboard(for deviceID: String?) -> DeviceDashboard {
        let selected = devices.filter { deviceID == nil || $0.id == deviceID }
        let activity = activities.filter { deviceID == nil || $0.deviceID == deviceID }
        return DeviceDashboard(
            scans: selected.reduce(0) { $0 + $1.scanCount } + (deviceID == nil ? unidentifiedScans : 0),
            reads: selected.reduce(0) { $0 + $1.readCount } + (deviceID == nil ? unidentifiedReads : 0),
            hfScans: activity.filter { $0.kind == .hfScan }.count,
            lfScans: activity.filter { $0.kind == .lfScan }.count,
            recentActivity: Array(activity.prefix(8))
        )
    }

    func dashboard(for selection: HomeStatsSelection) -> DeviceDashboard {
        switch selection {
        case .all: return dashboard(for: nil as String?)
        case .device(let identifier): return dashboard(for: identifier)
        case .family(let family):
            var totals = familyTotals[family] ?? DeviceFamilyTotals()
            if family == .proxmark3, let legacy = familyTotals[.proxmark3Easy] {
                totals.connections += legacy.connections
                totals.scans += legacy.scans
                totals.reads += legacy.reads
            }
            let activity = activities.filter { $0.deviceFamily?.normalOperationFamily == family }
            return DeviceDashboard(
                scans: totals.scans,
                reads: totals.reads,
                hfScans: activity.filter { $0.kind == .hfScan }.count,
                lfScans: activity.filter { $0.kind == .lfScan }.count,
                recentActivity: Array(activity.prefix(8))
            )
        }
    }

    func record(_ kind: DeviceActivityKind, profile: DeviceProfile) {
        guard let family = DeviceOperationProfiles.profile(for: profile)?.family else { return }
        let identifier = profile.hardware.uniqueIdentifier
        let date = now()
        familyTotals[family, default: DeviceFamilyTotals()].record(kind)
        if let identifier, let index = devices.firstIndex(where: { $0.id == identifier }) {
            devices[index].lastSeen = date
            if devices[index].family == nil { devices[index].family = family }
            switch kind {
            case .connected: devices[index].connectionCount += 1
            case .hfScan, .lfScan: devices[index].scanCount += 1
            case .readCard: devices[index].readCount += 1
            }
        } else if let identifier {
            let model = profile.hardware.displayName
            let ordinal = devices.filter { $0.model == model }.count + 1
            let name = ordinal == 1 ? model : model + " (" + String(ordinal) + ")"
            devices.append(SavedDevice(
                id: identifier, model: model, displayName: name,
                firstSeen: date, lastSeen: date,
                connectionCount: kind == .connected ? 1 : 0,
                scanCount: kind == .hfScan || kind == .lfScan ? 1 : 0,
                readCount: kind == .readCard ? 1 : 0,
                family: family
            ))
        } else {
            switch kind {
            case .hfScan, .lfScan: unidentifiedScans += 1
            case .readCard: unidentifiedReads += 1
            case .connected: break
            }
        }
        activities.insert(DeviceActivity(id: UUID(), deviceID: identifier ?? "unidentified:" + UUID().uuidString,
                                         kind: kind, date: date,
                                         deviceName: profile.hardware.displayName,
                                         deviceFamily: family), at: 0)
        activities = Array(activities.prefix(200))
        persist()
    }

    @discardableResult
    func rename(id: String, to name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = devices.firstIndex(where: { $0.id == id }) else { return false }
        devices[index].displayName = clean
        persist()
        let model = devices[index].model
        let generated = clean == model || clean.range(of: "^" + NSRegularExpression.escapedPattern(for: model) + #" \([0-9]+\)$"#,
                                                       options: .regularExpression) != nil
        return !generated
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(DeviceHistoryDocument(devices: devices, activities: activities,
                                                                      unidentifiedScans: unidentifiedScans,
                                                                      unidentifiedReads: unidentifiedReads,
                                                                      familyTotals: familyTotals))
            try data.write(to: file, options: .atomic)
        } catch { }
    }
}
