#if DEBUG
    // plume-allow: a page is a UIView on iPhone and iPad, so its stand-in is one too.
    import SwiftUI

    /// A page whose load outcome is controlled by a test or preview.
    final class FakePage: PageEngine {
        /// The current load callback, cleared on close.
        private(set) var report: ((Bool) -> Void)?
        let status = PageNavigation()
        private var history: [WebAddress] = []
        private var index = -1
        private var reloads = 0
        private var view: PlatformView?
        #if os(macOS)
            private weak var label: NSTextField?
        #else
            private weak var label: UILabel?
        #endif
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

        /// Creates a preview with a simulated web location and loading state.
        ///
        /// - Parameters:
        ///   - secure: Whether to show a secure site.
        ///   - long: Whether to fill the site label with a long host.
        ///   - progress: The fraction of the first load, or nil for a finished document.
        ///   - failed: Whether the latest navigation failed.
        /// - Returns: A preview model with no network access.
        static func website(secure: Bool = true, long: Bool = false, progress: Double? = nil, failed: Bool = false)
            -> BrowserModel
        {
            let model = preview("Saved page", phase: progress == nil ? .ready : .loading)
            let prefix = long ? String(repeating: "subdomain.", count: 16) : ""
            if let address = AddressInput.destination(prefix + "birds.example") {
                model.navigation.location = .web(address, secure: secure)
            }
            model.navigation.progress = progress
            model.navigation.failed = failed
            return model
        }

        func open(report: @escaping (Bool) -> Void) -> PlatformView {
            if let view { return view }
            // Like the web view, the document is a container. Disabling it must not dim its text twice.
            let view = PlatformView(frame: .zero)
            #if os(macOS)
                let label = NSTextField(wrappingLabelWithString: text)
                label.isSelectable = false
                label.textColor = .labelColor
                label.backgroundColor = .textBackgroundColor
                label.drawsBackground = true
                label.alignment = .center
                label.font = .preferredFont(forTextStyle: .headline)
            #else
                let label = UILabel()
                label.text = text
                label.numberOfLines = 0
                label.textAlignment = .center
                label.font = .preferredFont(forTextStyle: .headline)
                view.backgroundColor = .systemBackground
            #endif
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                label.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor),
            ])
            self.label = label
            self.view = view
            self.report = report
            return view
        }

        func perform(_ command: PageCommand) {
            switch command {
            case .visit(let address):
                history.removeSubrange((index + 1)...)
                history.append(address)
                index += 1
            case .back where index > 0: index -= 1
            case .forward where index + 1 < history.count: index += 1
            case .reload: reloads += 1
            case .stop:
                status.progress = nil
                return
            default: return
            }
            guard history.indices.contains(index) else { return }
            status.location = .web(history[index], secure: false)
            status.canGoBack = index > 0
            status.canGoForward = index + 1 < history.count
            let shown = "Saved page " + String(index + 1) + " reloads " + String(reloads)
            #if os(macOS)
                label?.stringValue = shown
            #else
                label?.text = shown
            #endif
            report?(true)
        }

        func allowsDefaultSwitch() async -> Bool { view != nil }

        func prepareForSleep(allowPicture: Bool) async -> PageRestoration? {
            guard view != nil else { return nil }
            return PageRestoration(address: history.indices.contains(index) ? history[index] : nil)
        }

        func close() {
            history = []
            index = -1
            reloads = 0
            status.reset()
            report = nil
            label = nil
            view = nil
        }
    }
#endif
