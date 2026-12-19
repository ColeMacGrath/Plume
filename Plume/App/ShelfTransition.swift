import SwiftUI

/// Coordinates an interruptible sheet with the window’s actual selected tab.
struct ShelfTransition: ViewModifier {
    /// The in-progress movement or the resting path back.
    @Binding var trip: ShelfTrip?
    /// Whether the page has replaced the background beneath the last frame.
    @Binding var revealingPage: Bool
    /// Token bounding the lifetime of a return capture.
    @Binding var captureID: UUID?
    /// Window-local tab store and picture policy.
    let tabs: TabsModel
    /// Whether another interaction needs the window.
    let blocked: Bool
    /// Whether the user requested an immediate switch.
    let still: Bool
    /// Reverses from the current position.
    let reverseTrip: () -> Void
    /// Moves back to the shelf with a picture or the local icon.
    let beginReturn: (NSImage?) -> Void
    /// Restores keyboard focus to the start page.
    let focusSearch: () -> Void

    func body(content: Content) -> some View {
        let moving = trip?.flight != nil && !blocked && !still
        let browser = tabs.current as? BrowserModel
        content
            .overlay {
                if moving, let trip, let flight = trip.flight {
                    GenieSheet(flight: flight, trip: trip, arrived: revealingPage)
                        .opacity(revealingPage ? 0 : 1)
                        .animation(revealingPage ? .smooth(duration: Theme.questionFade) : nil, value: revealingPage)
                    Button(action: reverseTrip) {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")
                    .accessibilityIdentifier("reverseShelf")
                    .keyboardShortcut(.cancelAction)
                }
            }
            .task(id: trip?.flight) {
                revealingPage = false
                guard let flight = trip?.flight else { return }
                let remaining = max(0, flight.length - Date.now.timeIntervalSince(flight.start))
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                guard trip?.flight == flight else { return }
                if flight.to == 0 {
                    trip = nil
                    focusSearch()
                } else {
                    revealingPage = true
                    do { try await Task.sleep(for: .seconds(Theme.questionFade)) } catch { return }
                    if trip?.flight == flight { trip?.settle() }
                }
            }
            .task(id: captureID) {
                guard let token = captureID, let browser, !blocked else { return }
                let preview = await browser.prepareForSleep(allowPicture: tabs.allowsPictures)
                guard captureID == token, !Task.isCancelled, browser === tabs.current,
                    !browser.navigation.canGoBack
                else { return }
                beginReturn(preview?.picture)
            }
            .task(id: captureID) {
                guard let token = captureID else { return }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                if token == captureID { beginReturn(nil) }
            }
            .onChange(of: blocked || still) {
                if blocked || still {
                    captureID = nil
                    if trip?.flight?.to == 0 { trip = nil } else { trip?.settle() }
                }
            }
            .onChange(of: tabs.session.selection) {
                guard let route = trip else { return }
                let expected = route.flight?.to == 0 ? route.home : route.pin.id
                if tabs.session.selection != expected { trip = nil; captureID = nil }
            }
    }
}
