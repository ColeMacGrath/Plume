import SwiftUI

/// Sends Find and zoom commands only to the active, unobstructed document.
struct ReadingCommands: Commands {
    #if os(macOS)
        @FocusedValue(\.sidebarActions) private var actions

        private var active: BrowserModel? {
            guard let actions, !actions.blocked, let browser = actions.browser,
                browser.phase == .ready, !browser.navigation.isLoading, browser.navigation.failure == nil,
                !browser.navigation.showingScripts, browser.navigation.exitWebsite == nil
            else { return nil }
            return browser
        }

        private var exportable: BrowserModel? {
            actions?.tabs.isPrivate == false ? active : nil
        }

    #else
        @FocusedValue(Stage.self) private var stage
        private var active: BrowserModel? { stage?.readablePage }

        private var exportable: BrowserModel? { stage?.browser.space.isPrivate == false ? active : nil }

        private var cleanLink: URL? {
            exportable.flatMap { PageOutput.link($0.navigation.location) }
        }
    #endif

    var body: some Commands {
        CommandGroup(replacing: .printItem) {
            #if os(macOS)
                if let page = exportable, let link = PageOutput.link(page.navigation.location) {
                    ShareLink(item: link) { Text("Share clean link") }
                } else {
                    Button("Share clean link") {}.disabled(true)
                }
                Divider()
                Button("Save Full Page as PDF…") { exportable?.output = true }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!PageOutput.saving || exportable == nil || exportable?.output != nil)
                Button("Print…") { exportable?.output = false }
                    .keyboardShortcut("p")
                    .disabled(!PageOutput.printing || exportable == nil || exportable?.output != nil)
            #else
                Button("Share clean link") {
                    if let cleanLink { stage?.sheet = .share(cleanLink) }
                }
                .disabled(cleanLink == nil)
                Button("Print…") { exportable?.requestPrint() }
                    .keyboardShortcut("p")
                    .disabled(exportable?.draft.isEmpty != true)
            #endif
        }
        // On iPad the Page menu opens the system navigator, which owns next and previous.
        #if os(macOS)
            CommandGroup(after: .textEditing) {
                Divider()
                Button("Find on page") { active?.finder.show() }
                    .keyboardShortcut("f").disabled(active == nil)
                Button("Next match") { active?.finder.move(backwards: false) }
                    .keyboardShortcut("g")
                    .disabled(active?.finder.visible != true || active?.finder.text.isEmpty != false)
                Button("Previous match") { active?.finder.move(backwards: true) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(active?.finder.visible != true || active?.finder.text.isEmpty != false)
            }
        #endif
        CommandGroup(after: .toolbar) {
            Button("Zoom In") { active?.navigation.changeZoom?(1) }
                .keyboardShortcut("=")
                .disabled(active == nil || active?.navigation.zoom == SiteZoom.levels.last)
            Button("Zoom Out") { active?.navigation.changeZoom?(-1) }
                .keyboardShortcut("-")
                .disabled(active == nil || active?.navigation.zoom == SiteZoom.levels.first)
            Button {
                active?.navigation.changeZoom?(0)
            } label: {
                if let percent = active?.navigation.zoom, percent != 100 {
                    Text("Actual Size (\(percent)%)")
                } else {
                    Text("Actual Size")
                }
            }
            .keyboardShortcut("0")
            .disabled(active == nil)
        }
    }
}
