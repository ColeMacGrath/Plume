import AVFoundation
import SwiftUI

/// Shows the verified address, certificate, device choices and page scale in one place.
struct SiteSummary: View {
    /// The currently mounted page.
    let page: PageNavigation
    /// The trusted authority, separate from any certificate-supplied text.
    let site: String
    /// The ordinary permission store, absent for temporary windows.
    let permissions: SitePanelModel?
    @State private var cameraBlocked = false
    @State private var microphoneBlocked = false
    @State private var expanded = false
    @State private var info: ConnectionInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.inset) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: page.secureSite == site ? "lock.fill" : "exclamationmark.triangle")
                    .accessibilityHidden(true)
                Text(verbatim: site).font(.headline).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Done") { page.showingScripts = false }.keyboardShortcut(.cancelAction)
            }
            if page.secureSite == site {
                DisclosureGroup("Encrypted connection", isExpanded: $expanded) {
                    if let info, page.siteDetailsSite == site {
                        VStack(alignment: .leading, spacing: Theme.compact) {
                            Text("Certificate subject").font(.caption)
                            Text(verbatim: info.subject).textSelection(.enabled)
                            if let expiry = info.expiry {
                                Text("Valid until \(expiry, format: .dateTime.year().month().day())")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("Certificate details unavailable.")
                    }
                }
                .onAppear {
                    // While loading, connection details are the entire read-only panel.
                    if page.isLoading { expanded = true }
                }
                .task(id: expanded) {
                    if expanded && page.siteDetailsSite == site { info = page.certificate?() } else { info = nil }
                }
            } else {
                Text("Not secure").fontWeight(.semibold)
            }
            if page.scriptSite == site {
                HStack {
                    HStack(spacing: Theme.gap) {
                        Image(systemName: "textformat.size").accessibilityHidden(true)
                        Text("Page zoom").font(Theme.body.weight(.medium))
                    }
                    Spacer()
                    Button("Zoom Out", systemImage: "minus") { zoom(-1) }
                        .labelStyle(ZoomSymbol()).accessibilityLabel("Zoom Out").disabled(
                            page.zoom == SiteZoom.levels.first)
                    Button {
                        zoom(0)
                    } label: {
                        Text(verbatim: "\(page.zoom)%").monospacedDigit()
                    }
                    .help("Actual Size")
                    Button("Zoom In", systemImage: "plus") { zoom(1) }
                        .labelStyle(ZoomSymbol()).accessibilityLabel("Zoom In").disabled(
                            page.zoom == SiteZoom.levels.last)
                }
                .controlSize(Theme.panelControl)
                if let permissions {
                    if cameraBlocked {
                        HStack(spacing: Theme.gap) {
                            Image(systemName: "video.slash").accessibilityHidden(true)
                            Text("Camera blocked by macOS")
                        }
                    }
                    if microphoneBlocked {
                        HStack(spacing: Theme.gap) {
                            Image(systemName: "mic.slash").accessibilityHidden(true)
                            Text("Microphone blocked by macOS")
                        }
                    }
                    if page.showsDeviceAccess {
                        PermissionIndicators(page: page) {
                            guard page.secureSite == site, page.scriptSite == site,
                                page.showingScripts
                            else { return }
                            page.endAlerts()
                            permissions.reset(site)
                        }
                    }
                    if let entries = permissions.savedEntries(for: page) {
                        SavedPermissions(model: permissions, entries: entries)
                        if !page.showsDeviceAccess {
                            Button("Reset site permissions") {
                                guard page.secureSite == site, page.scriptSite == site,
                                    page.showingScripts
                                else { return }
                                page.endAlerts()
                                permissions.reset(site)
                            }
                        }
                    } else {
                        HStack(spacing: Theme.gap) {
                            Image(systemName: "hand.raised").accessibilityHidden(true)
                            Text("No saved device permissions")
                        }
                        .font(Theme.statusLine.weight(.medium))
                    }
                }
                Divider()
            }
        }
        .onAppear {
            guard permissions != nil else { return }
            cameraBlocked = Self.blocked(.video)
            microphoneBlocked = Self.blocked(.audio)
        }
    }

    private func zoom(_ direction: Int) {
        guard page.scriptSite == site, page.showingScripts else { return }
        page.changeZoom?(direction)
    }

    private static func blocked(_ type: AVMediaType) -> Bool {
        let state = AVCaptureDevice.authorizationStatus(for: type)
        return state == .denied || state == .restricted
    }
}

/// Gives the flat minus the height of a line of text, so its button is as tall as the ones beside it.
///
/// VoiceOver gets no title from this style, so each button names itself.
private struct ZoomSymbol: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            Text(verbatim: "0").hidden()
            configuration.icon
        }
    }
}
