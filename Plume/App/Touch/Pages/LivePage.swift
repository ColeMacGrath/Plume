import SwiftUI

/// A web page and every message that can stand in its place, in the same order as on the Mac.
struct LivePage: View {
    /// The tab.
    let tab: TouchTab
    /// The page.
    let model: BrowserModel
    /// The window.
    let stage: Stage
    /// Whether the bar talks about this tab.
    let isCurrent: Bool
    @State private var isShielding = false

    private var isVisible: Bool { model.phase == .ready && model.navigation.failure == nil }

    var body: some View {
        let page = model.navigation, window = stage.paneWindow(of: tab), isAsking = stage.isAsking(tab)
        ZStack {
            if model.phase != .failed {
                PageHost(
                    tab: tab, model: model, covered: window.pageInsets, room: window.scrollRoom,
                    isShielded: isAsking || isShielding,
                    isUnread: !isVisible || stage.isGridShown || stage.card != nil,
                    moved: isCurrent ? { [weak stage] in stage?.scrolled($0) } : nil,
                    pulled: isCurrent ? { [weak stage] in stage?.trackpadPulled($0) } : nil
                )
                .ignoresSafeArea()
                .opacity(isVisible ? 1 : 0)
                // VoiceOver reads web pages through their own process, so a hidden page also has to leave the screen.
                .offset(x: isVisible ? 0 : 20_000)
            }
            message(page).safeAreaPadding(window.messageInsets)
        }
        .overlay(alignment: .top) {
            if model.outputFailed {
                Button("Couldn’t finish printing or saving. Check the page and try again.") {
                    model.outputFailed = false
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.glass)
                .padding(.top, window.insets.top + 8)
            }
        }
        .task(id: page.routerReview?.site) { await page.openSavedHTTPVisit() }
        .task(id: model.output) { await model.presentOutput() }
        .task(id: isAsking) {
            // A tap meant for the question must not reach the page right after it.
            if isAsking {
                isShielding = true
            } else if isShielding {
                do { try await Task.sleep(for: Theme.shieldDelay) } catch { return }
                if !Task.isCancelled { isShielding = false }
            }
        }
        .onChange(of: page.isLoading) { _, isLoading in if isLoading { stage.followed(tab) } }
        .onDisappear {
            page.video.end()
            page.dismissPanels()
        }
    }

    @ViewBuilder private func message(_ page: PageNavigation) -> some View {
        if let picture = model.picture {
            Image(uiImage: picture).resizable().scaledToFill().ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .task { await model.expirePicture() }
        } else if let offer = page.currentHTTPVisit {
            HTTPWarning(
                page: page,
                cancel: {
                    if page.routerReview != nil { return }
                    if model.phase == .failed { stage.newTab(from: stage.lastTap) } else { model.returnToPage() }
                }, offer: offer
            )
            .id(offer.plain)
        } else if model.phase == .failed {
            RecoveryPage(
                reason: page.failure ?? .unavailable, retry: { tab.reload() },
                newTab: { stage.newTab(from: stage.lastTap) }, connection: page.connectionFailure,
                reviewHTTP: reviewHTTP, missingHTTPS: page.missingHTTPS, home: page.missingSite,
                openHome: model.openSite, openLink: openLink, stop: page.stop,
                reopen: model.canReopen ? { model.reopen($0) } : nil,
                closeTab: { stage.closeTab(tab, from: stage.lastTap) }, play: stage.play)
        } else if let reason = page.failure {
            RecoveryPage(
                reason: reason, retry: page.retryAddress == nil ? nil : { model.retryFailure() },
                back: { model.returnToPage() }, previous: page.location, connection: page.connectionFailure,
                reviewHTTP: reviewHTTP, missingHTTPS: page.missingHTTPS, home: page.missingSite,
                openHome: model.openSite, openLink: openLink, play: stage.play)
        } else if model.phase == .loading {
            // The plain page color behind this fills the window. Progress runs around the main button instead.
            if stage.isMac { LoadProgress(status: page).frame(maxHeight: .infinity, alignment: .top) }
        }
    }

    private var openLink: (WebAddress) -> Void { { stage.newTab($0, from: stage.lastTap) } }

    private var reviewHTTP: (() -> Void)? {
        let page = model.navigation
        guard let review = page.routerReview else { return nil }
        return {
            guard page.routerReview == review, !page.passive, !page.previewOnly, !page.isLoading else { return }
            page.httpOffer = review
        }
    }
}
