import AppKit
import SwiftUI
import WebKit

/// A pair of offline tabs for trying magnification and WebKit's own video controls.
struct PinchView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        PinchStage()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class PinchStage: NSView {
    private var replayTask: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private let video = PinchPage()
    private let notes = PinchPage()
    private let choices = NSStackView()
    private let overview = NSButton(title: "Show tabs", target: nil, action: nil)

    init() {
        super.init(frame: .zero)
        overview.target = self
        overview.action = #selector(showTabs)
        let movie = NSButton(title: "Orbit video", target: self, action: #selector(showVideo))
        let reading = NSButton(title: "Orbit notes", target: self, action: #selector(showNotes))
        choices.addArrangedSubview(movie)
        choices.addArrangedSubview(reading)
        choices.spacing = 20
        for page in [notes, video] {
            addSubview(page)
            page.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: topAnchor, constant: 64),
                page.leadingAnchor.constraint(equalTo: leadingAnchor),
                page.trailingAnchor.constraint(equalTo: trailingAnchor),
                page.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            page.presentTabs = { [weak self] in self?.showTabs() }
        }
        for control in [choices, overview] {
            addSubview(control)
            control.translatesAutoresizingMaskIntoConstraints = false
            control.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        }
        choices.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        overview.topAnchor.constraint(equalTo: topAnchor, constant: 30).isActive = true
        loading = Task { [weak video] in
            let html = await Self.videoPage()
            guard !Task.isCancelled else { return }
            video?.loadHTMLString(html, baseURL: nil)
        }
        notes.open("PinchReading", extension: "html")
        showVideo()
        if UserDefaults.standard.bool(forKey: "lab-pinch-replay") {
            replayTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(1))
                    guard NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
                    self?.video.handle(-0.2, phase: .began, center: .zero)
                    self?.showNotes()
                    self?.video.handle(-0.2, phase: .changed, center: .zero)
                    self?.video.handle(0, phase: .ended, center: .zero)
                    print("PINCH notes remain", self?.notes.isHidden == false)
                    try await Task.sleep(for: .milliseconds(300))
                    await LabCamera.show("before")
                    self?.notes.handle(-0.04, phase: .began, center: .zero)
                    try await Task.sleep(for: .milliseconds(100))
                    await LabCamera.show("first")
                    self?.notes.handle(0, phase: .cancelled, center: .zero)
                    self?.notes.replay()
                } catch {
                    return
                }
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    deinit { loading?.cancel(); replayTask?.cancel() }

    @concurrent private static func videoPage() async -> String {
        guard let url = Bundle.main.url(forResource: "Orbit", withExtension: "mp4") else {
            return "<p>Video sample missing.</p>"
        }
        do {
            let clip = try Data(contentsOf: url).base64EncodedString()
            return """
                <!doctype html><html lang="en"><title>Orbit</title>
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; media-src data:; style-src 'unsafe-inline'">
                <body style="margin:0;background:#112b36">
                <video style="width:100vw;height:100vh" aria-label="Orbit" controls autoplay muted playsinline
                    src="data:video/mp4;base64,\(clip)"></video></body></html>
                """
        } catch {
            return "<p>Video sample could not be read.</p>"
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "9": showTabs()
            case "1": showVideo()
            case "2": showNotes()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    @objc private func showTabs() {
        video.resetGesture()
        notes.resetGesture()
        video.isHidden = true
        notes.isHidden = true
        overview.isHidden = true
        choices.isHidden = false
    }

    @objc private func showVideo() { select(video) }
    @objc private func showNotes() { select(notes) }

    private func select(_ page: PinchPage) {
        choices.isHidden = true
        overview.isHidden = false
        video.isHidden = page !== video
        notes.isHidden = page !== notes
        video.resetGesture()
        notes.resetGesture()
    }
}

private final class PinchPage: WKWebView {
    private enum Route { case idle, undecided, overview, zoom }
    private var route = Route.idle
    private var progress: CGFloat = 0
    var presentTabs: (() -> Void)?

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        super.init(frame: .zero, configuration: configuration)
        allowsMagnification = false
        allowsBackForwardNavigationGestures = true
    }

    required init?(coder: NSCoder) { nil }

    func open(_ name: String, extension suffix: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: suffix) else {
            loadHTMLString("<p>Sample file missing.</p>", baseURL: nil)
            return
        }
        loadFileURL(url, allowingReadAccessTo: url)
    }

    override func magnify(with event: NSEvent) {
        handle(event.magnification, phase: event.phase, center: convert(event.locationInWindow, from: nil))
    }

    func resetGesture() {
        route = .idle
        progress = 0
        alphaValue = 1
    }

    func handle(_ delta: CGFloat, phase: NSEvent.Phase, center: CGPoint) {
        guard !isHidden else { return }
        if phase.contains(.began) {
            resetGesture()
            route = .undecided
        }
        guard route != .idle else { return }
        if phase.contains(.cancelled) {
            resetGesture()
            return
        }
        if route == .undecided && delta != 0 {
            route = magnification == 1 && delta < 0 ? .overview : .zoom
        }
        switch route {
        case .idle, .undecided: break
        case .overview:
            progress = min(1, max(0, progress - delta / 0.35))
            alphaValue = 1 - 0.8 * progress
        case .zoom:
            if delta != 0 {
                setMagnification(min(5, max(1, magnification + delta)), centeredAt: center)
            }
        }
        if phase.contains(.ended) {
            let committed = progress >= 0.5
            resetGesture()
            if committed { presentTabs?() }
        }
    }

    func replay() {
        let clock = ContinuousClock()
        for _ in 0..<5 {
            let elapsed = clock.measure {
                handle(-0.04, phase: .began, center: .zero)
            }
            print("PINCH first", elapsed, alphaValue)
            handle(0, phase: .cancelled, center: .zero)
            print("PINCH cancelled", alphaValue)
        }
        handle(0, phase: .began, center: .zero)
        handle(0.5, phase: .changed, center: .zero)
        handle(0, phase: .ended, center: .zero)
        print("PINCH zoom", magnification)
        handle(-0.6, phase: .began, center: .zero)
        handle(0, phase: .ended, center: .zero)
        print("PINCH return", magnification, isHidden)
        handle(-0.2, phase: .began, center: .zero)
        handle(0, phase: .ended, center: .zero)
        print("PINCH overview", isHidden)
    }
}

#Preview { PinchView() }
