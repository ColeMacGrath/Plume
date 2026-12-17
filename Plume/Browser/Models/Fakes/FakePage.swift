#if DEBUG
    import AppKit

    /// A page whose load outcome is controlled by a test or preview.
    final class FakePage: PageEngine {
        /// The current load callback, cleared on close.
        private(set) var report: ((Bool) -> Void)?
        private var view: NSView?
        private let text: String

        /// Creates a stand-in for a document without starting WebKit.
        ///
        /// - Parameter text: The sample text to show when ready.
        init(text: String = "") {
            self.text = text
        }

        /// Creates a model already in the requested presentation for a preview.
        ///
        /// - Parameters:
        ///   - text: The sample page contents.
        ///   - phase: The state to display.
        /// - Returns: An isolated browser model backed by this fake.
        static func preview(_ text: String = "", phase: BrowserModel.Phase = .ready) -> BrowserModel {
            let engine = FakePage(text: text)
            let model = BrowserModel(engine: engine)
            _ = model.open()
            if phase != .loading { engine.report?(phase == .ready) }
            return model
        }

        func open(report: @escaping (Bool) -> Void) -> NSView {
            if let view { return view }
            let view = NSTextField(wrappingLabelWithString: text)
            self.view = view
            self.report = report
            return view
        }

        func close() {
            report = nil
            view = nil
        }
    }
#endif
