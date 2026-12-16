import SwiftUI

/// The window of step 1.1: the page on the left, and what happened on the right.
struct ExtensionsView: View {
    @State private var experiment = ExtensionsExperiment()

    var body: some View {
        HSplitView {
            if let webView = experiment.webView {
                LabWebView(webView: webView)
                    .frame(minWidth: 600, maxWidth: .infinity, maxHeight: .infinity)
            }
            ScrollView {
                Text(verbatim: experiment.log.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .frame(minWidth: 260)
        }
        .task { await experiment.run() }
    }
}
