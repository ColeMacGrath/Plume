import SwiftUI

/// One native warning per Chromium outage in this window, or per isolated HTTP document.
struct BrowsingNotice: ViewModifier {
    /// The foreground browser document.
    let page: PageNavigation?
    /// Suppresses the notice during prompts, transitions and full-screen media.
    let visible: Bool
    /// Whether the owner requested Chromium protection.
    let safeBrowsing: Bool
    @State private var outageShown = false
    @State private var showing = false
    @State private var hovering = false
    @State private var previous: ObjectIdentifier?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.plumeTheme) private var theme

    private var message: String? {
        guard let page, case .web(let address, _) = page.location else { return nil }
        switch page.systemDenial {
        #if os(macOS)
            case .microphone:
                return String(
                    localized:
                        "macOS blocked the microphone. In System Settings → Privacy & Security → Microphone, allow Plume, then retry the call."
                )
            case .camera:
                return String(
                    localized:
                        "macOS blocked the camera. In System Settings → Privacy & Security → Camera, allow Plume, then retry the call."
                )
            case .location:
                return String(
                    localized:
                        "macOS blocked your location. In System Settings → Privacy & Security → Location Services, allow Plume, then reload the page."
                )
        #else
            case .microphone:
                return String(
                    localized: "The microphone is off for Plume. Turn it on in Settings, then retry the call.")
            case .camera:
                return String(localized: "The camera is off for Plume. Turn it on in Settings, then retry the call.")
            case .location:
                return String(localized: "Location is off for Plume. Turn it on in Settings, then reload the page.")
        #endif
        default: break
        }
        if address.url.scheme == "http" {
            let site = address.authority + (address.url.port == nil ? ":80" : "")
            guard page.httpExceptions?.allows(site) == true else { return nil }
            return String(localized: "Unencrypted HTTP connection to \(site).")
        }
        #if PLUME_STORE
            return nil
        #else
            guard safeBrowsing && page.engine == .chromium && !page.threatChecked && !page.checkingThreat else {
                return nil
            }
            return String(
                localized: "Safe Browsing unavailable. Plume can’t check this page for phishing or malware right now.")
        #endif
    }

    private var symbol: String {
        switch page?.systemDenial {
        case .microphone: "mic.slash"
        case .camera: "video.slash"
        case .location: "location.slash"
        default: "exclamationmark.shield"
        }
    }

    func body(content: Content) -> some View {
        let current = page.map(ObjectIdentifier.init)
        let notice = message
        content.overlay(alignment: .top) {
            if visible, showing, let notice {
                HStack(spacing: Theme.gap) {
                    Image(systemName: symbol)
                        .accessibilityHidden(true)
                    Text(verbatim: notice)
                        .font(Theme.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Dismiss", systemImage: "xmark.circle") { dismiss() }
                        .labelStyle(.iconOnly).focused($focused)
                }
                .padding(Theme.inset)
                .frame(maxWidth: Theme.line)
                .foregroundStyle(theme.ink)
                .background {
                    RoundedRectangle(cornerRadius: Theme.noticeRadius)
                        .fill(theme.surface)
                        .shadow(color: theme.shadow, radius: Theme.space)
                }
                .padding(.top, Theme.outer)
                .transition(still ? .identity : .move(edge: .top))
                .onHover { hovering = $0 }
                .accessibilityAction(.escape) { dismiss() }
                .onAppear { AccessibilityNotification.Announcement(notice).post() }
                .onDisappear { hovering = false }
                .id(notice)
                .task(id: hovering || focused) {
                    guard !hovering && !focused else { return }
                    do { try await Task.sleep(for: .seconds(page?.systemDenial == nil ? 4 : 10)) } catch { return }
                    dismiss()
                }
            }
        }
        #if !PLUME_STORE
            .onChange(of: safeBrowsing) { if !safeBrowsing { outageShown = false } }
            .onChange(of: page?.threatChecked) { if page?.threatChecked == true { outageShown = false } }
        #endif
        .onChange(of: current) { showing = false }
        .onChange(of: visible ? notice : nil, initial: true) {
            guard visible, notice != nil, let page else { showing = false; return }
            if page.systemDenial != nil {
                showing = true
                return
            }
            #if !PLUME_STORE
                if page.engine == .chromium {
                    guard !outageShown else { return }
                    outageShown = true
                    showing = true
                    return
                }
            #endif
            guard previous != current else { return }
            previous = current
            showing = true
        }
    }

    private func dismiss() {
        withAnimation(still ? nil : .easeOut(duration: Theme.questionFade)) { showing = false }
    }
}
