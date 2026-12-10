import Foundation

extension CardLibrary {
    func emulationImage(for card: SavedCard) -> IClassImage? {
        guard card.identity.technology == "iCLASS / PicoPass", card.identity.frequency == .hf else { return nil }
        for capture in (try? deepCaptures(for: card)) ?? [] where capture.coverage == .complete {
            if let data = capture.imageData,
               let image = try? IClassImage(data: data, expectedCSN: card.identity.identifier) { return image }
        }
        for artifact in (try? artifacts(for: card)) ?? [] where artifact.kind == .dump {
            if let data = try? verifiedArtifactData(artifact),
               let image = try? IClassImage.importData(data, expectedCSN: card.identity.identifier) { return image }
        }
        return nil
    }

    func importEmulationImage(for card: SavedCard, from file: URL) throws {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 64 * 1024 else {
            throw IClassImageError.incompatible
        }
        _ = try IClassImage.importData(Data(contentsOf: file), expectedCSN: card.identity.identifier)
        try importDump(for: card, from: file, name: "iCLASS emulation image")
    }
}
