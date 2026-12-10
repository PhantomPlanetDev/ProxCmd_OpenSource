struct BasicCardInfo: Codable, Equatable {
    let technology: String
    let identifier: String
    let identifierLabel: String
    let frequency: ScanFrequency
    let atqa: String?
    let sak: String?
    let clock: String?
    let rawOutput: String
}
