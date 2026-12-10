import Foundation

struct IClassCaptureCommand {
    let clientCommand: String
    let directory: URL
    var imageURL: URL { directory.appending(path: "capture.bin") }

    init(information: IClassCardInfo, directory: URL) throws {
        guard directory.isFileURL,
              directory.path.range(of: #"^[a-zA-Z0-9/_ .-]+$"#, options: .regularExpression) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var command = "hf iclass dump -f \"" + directory.appending(path: "capture").path + "\""
        for (flag, key) in [("-k", information.reportedAA1Key), ("--credit", information.reportedAA2Key)] {
            if let key {
                guard let bytes = IClassImage.hexBytes(key), bytes.count == 8 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                command += " " + flag + " " + bytes.map { String(format: "%02X", $0) }.joined()
            }
        }
        self.directory = directory
        clientCommand = command
    }
}
