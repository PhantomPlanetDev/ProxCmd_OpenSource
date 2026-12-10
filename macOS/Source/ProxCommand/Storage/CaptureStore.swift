import CryptoKit
import Foundation

enum CaptureStoreError: LocalizedError {
    case empty
    case tooLarge
    case invalidName
    case corrupted

    var errorDescription: String? {
        switch self {
        case .empty: "The selected file is empty."
        case .tooLarge: "The selected file exceeds 32 MB."
        case .invalidName: "Enter a capture name."
        case .corrupted: "The saved capture has changed or is damaged. Import the original file again."
        }
    }
}

struct CaptureStore {
    let rootURL: URL

    init(rootURL: URL? = nil) {
        self.rootURL = rootURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ProxCmdCommunity/Captures")
    }

    func load() throws -> [CaptureRecord] {
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
            .map { directory in
                try JSONDecoder().decode(CaptureRecord.self, from: Data(contentsOf: directory.appending(path: "capture.json")))
            }
            .sorted { $0.importedAt > $1.importedAt }
    }

    func importFile(_ source: URL, name: String, linkedCardID: UUID? = nil, at date: Date = Date()) throws -> CaptureRecord {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw CaptureStoreError.invalidName }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw CaptureStoreError.empty }
        guard let size = values.fileSize, size > 0 else { throw CaptureStoreError.empty }
        guard size <= 32 * 1024 * 1024 else { throw CaptureStoreError.tooLarge }
        let data = try Data(contentsOf: source)
        let record = CaptureRecord(id: UUID(), name: clean, sourceFileName: source.lastPathComponent,
                                   importedAt: date, byteCount: data.count,
                                   sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                                   format: NumericSampleParser.parse(data) == nil ? .opaque : .numericSamples,
                                   linkedCardID: linkedCardID)
        let directory = rootURL.appending(path: record.id.uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: "capture.bin"), options: .atomic)
        try JSONEncoder().encode(record).write(to: directory.appending(path: "capture.json"), options: .atomic)
        return record
    }

    func verifiedData(for record: CaptureRecord) throws -> Data {
        let data = try Data(contentsOf: fileURL(for: record))
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == record.byteCount, hash == record.sha256 else { throw CaptureStoreError.corrupted }
        return data
    }

    func fileURL(for record: CaptureRecord) -> URL {
        rootURL.appending(path: record.id.uuidString + "/capture.bin")
    }

    func link(_ record: CaptureRecord, to cardID: UUID?) throws -> CaptureRecord {
        _ = try verifiedData(for: record)
        var updated = record
        updated.linkedCardID = cardID
        let file = rootURL.appending(path: record.id.uuidString + "/capture.json")
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        return updated
    }
}
