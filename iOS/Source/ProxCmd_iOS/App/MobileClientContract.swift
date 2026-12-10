import Foundation
import CryptoKit

nonisolated enum MobileClientContract {
    private struct Review: Decodable {
        let sourceRevision: String
        let capabilities: Int
        let catalogRevision: String
        let catalogSHA256: String
        let reviewedCommands: [String]
    }
    private static let verified: (ReviewedTerminalCatalog, Set<String>)? = {
        guard let reviewURL = Bundle.main.url(forResource: "NativeCommandReview", withExtension: "json"),
              let catalogURL = Bundle.main.url(forResource: "TerminalCommandCatalog", withExtension: "json"),
              let reviewData = try? Data(contentsOf: reviewURL), let catalogData = try? Data(contentsOf: catalogURL),
              let review = try? JSONDecoder().decode(Review.self, from: reviewData),
              let catalog = try? JSONDecoder().decode(ReviewedTerminalCatalog.self, from: catalogData),
              review.sourceRevision == MobileClientIdentity.revision,
              review.capabilities == MobileClientIdentity.capabilities,
              review.catalogRevision == catalog.identity.source_revision,
              SHA256.hash(data: catalogData).map({ String(format: "%02x", $0) }).joined() == review.catalogSHA256,
              Set(catalog.commands.map(\.command)).count == catalog.commands.count else { return nil }
        return (catalog, Set(review.reviewedCommands))
    }()
    static var catalog: ReviewedTerminalCatalog? { verified?.0 }
    static var reviewedCommands: Set<String> { verified?.1 ?? [] }
}
