import SwiftUI
import AppKit

struct ConnectionFailureSheet: View {
    let evidence: ConnectionFailureEvidence
    @Environment(\.dismiss) private var dismiss

    private var transcript: String {
        [evidence.message, evidence.executable.map { "Client: " + $0 },
         evidence.executableHash.map { "SHA-256: " + $0 },
         evidence.endpoint.map { "Endpoint: " + $0 }, evidence.rawOutput].compactMap { $0 }.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connection · Raw Output").font(.headline)
            ScrollView { Text(transcript).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            HStack {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(transcript, forType: .string)
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(20).frame(width: 680, height: 440)
    }
}
