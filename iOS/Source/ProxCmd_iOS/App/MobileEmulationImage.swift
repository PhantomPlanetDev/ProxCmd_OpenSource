import Foundation

struct MobileEmulationImage {
    let directory: URL
    let loadCommand: String
    init(image: IClassImage) throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "MobileEmulate-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appending(path: "image.bin")
        do { try image.data.write(to: file, options: .atomic) }
        catch { try? FileManager.default.removeItem(at: directory); throw error }
        loadCommand = "hf iclass eload -f \"" + file.path + "\""
    }
    func remove() { try? FileManager.default.removeItem(at: directory) }
}
