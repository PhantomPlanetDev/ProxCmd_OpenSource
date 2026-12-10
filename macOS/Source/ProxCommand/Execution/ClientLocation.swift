import Foundation

enum ClientLocation {
    static var preferredPM5URL: URL? {
        PM5DevelopmentActivationStore.applicationSupport.verifiedRuntime()?.clientURL ?? bundledURL
    }

    nonisolated static var bundledURL: URL? {
        Bundle.main.url(forResource: "ProxmarkClient", withExtension: "bundle")?
            .appending(path: "Contents/MacOS/proxmark3")
    }

    nonisolated static var proxmark3URL: URL? {
        bundledURL
    }
}
