import CryptoKit
import Foundation

struct ControlledWriteEvidenceStore {
    let rootURL: URL

    nonisolated init(rootURL: URL? = nil) {
        self.rootURL = rootURL ?? CardLibraryStore().rootURL.appending(path: "Write Operations")
    }

    func saveBefore(_ review: ControlledWriteReview, at date: Date = Date()) throws -> ControlledWriteRecord {
        let directory = directory(for: review.draft.cardID, id: review.evidenceID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try review.before.rawOutput.write(to: directory.appending(path: "before-output.txt"),
                                          atomically: true, encoding: .utf8)
        try review.backup.rawOutput.write(to: directory.appending(path: "backup-output.txt"),
                                          atomically: true, encoding: .utf8)
        try review.backup.data.write(to: directory.appending(path: "backup.bin"), options: .atomic)
        for name in ["before-output.txt", "backup-output.txt", "backup.bin"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                  ofItemAtPath: directory.appending(path: name).path)
        }
        let hash = SHA256.hash(data: review.backup.data).map { String(format: "%02x", $0) }.joined()
        let record = ControlledWriteRecord(id: review.evidenceID, cardID: review.draft.cardID,
                                           protocolKind: review.draft.protocolKind,
                                           target: review.draft.target,
                                           changeSummary: review.draft.changeSummary,
                                           beforeFingerprint: review.before.fingerprint,
                                           expectedAfterFingerprint: review.draft.expectedAfterFingerprint,
                                           intendedWord: review.draft.intendedWord,
                                           backupSHA256: hash, createdAt: date,
                                           writeStarted: false, verified: false, failure: nil)
        try saveMetadata(record)
        return record
    }

    func saveAfter(_ record: ControlledWriteRecord, receipt: WriteReceipt?,
                   verification: WriteTargetEvidence?, failure: String?) throws -> ControlledWriteRecord {
        let directory = directory(for: record.cardID, id: record.id)
        if let receipt {
            try receipt.rawOutput.write(to: directory.appending(path: "write-output.txt"),
                                        atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                  ofItemAtPath: directory.appending(path: "write-output.txt").path)
        }
        if let verification {
            try verification.rawOutput.write(to: directory.appending(path: "after-output.txt"),
                                             atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                  ofItemAtPath: directory.appending(path: "after-output.txt").path)
        }
        var updated = record
        updated.writeStarted = true
        updated.verified = verification?.identity == record.target &&
            verification?.fingerprint == record.expectedAfterFingerprint && failure == nil
        updated.failure = failure
        try saveMetadata(updated)
        return updated
    }

    func verifyBackup(for record: ControlledWriteRecord) throws -> Bool {
        let data = try Data(contentsOf: directory(for: record.cardID, id: record.id).appending(path: "backup.bin"))
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return !data.isEmpty && hash == record.backupSHA256
    }

    func backupURL(for record: ControlledWriteRecord) -> URL {
        directory(for: record.cardID, id: record.id).appending(path: "backup.bin")
    }

    private func saveMetadata(_ record: ControlledWriteRecord) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = directory(for: record.cardID, id: record.id).appending(path: "write.json")
        try encoder.encode(record).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func directory(for cardID: UUID, id: UUID) -> URL {
        rootURL.appending(path: cardID.uuidString + "/write-evidence/" + id.uuidString,
                          directoryHint: .isDirectory)
    }
}
