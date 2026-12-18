import SwiftUI

/// Actions belonging to the focused browser window, independent of the key view.
struct SidebarActions {
    /// Whether a modal decision or video owns the window.
    let blocked: Bool
    /// Whether a sidebar column is reserved.
    let fixed: Bool
    /// Whether the sidebar controls already handle shortcuts.
    let visible: Bool
    /// The current tab list.
    let tabs: TabsModel
    /// The selected page, if open.
    let browser: BrowserModel?
    /// Adds or removes the reserved column.
    let toggle: () -> Void
    /// Opens the address field without changing the document width.
    let edit: () -> Void
    /// Opens the list for arrow-key selection.
    let browse: () -> Void
}

extension FocusedValues {
    /// The keyboard commands for the active browser window.
    @Entry var sidebarActions: SidebarActions?
}

/// Keeps shortcuts available while the sidebar's controls are absent from the window.
struct SidebarCommands: Commands {
    @FocusedValue(\.sidebarActions) private var actions

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button {
                actions?.toggle()
            } label: {
                if actions?.fixed == true { Text("Hide Sidebar") } else { Text("Show Sidebar") }
            }
            .keyboardShortcut("s", modifiers: [.control, .command])
            .disabled(actions?.blocked != false)
            if let actions, !actions.visible && !actions.blocked {
                Button("Focus tabs", action: actions.browse).keyboardShortcut("9")
                Button("New tab") { actions.tabs.add() }
                    .keyboardShortcut("t")
                    .disabled(actions.tabs.session.tabs.count >= 1000)
                if let tab = actions.tabs.selected {
                    Button {
                        actions.tabs.togglePin()
                    } label: {
                        if tab.pinned { Text("Unpin tab") } else { Text("Pin tab") }
                    }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                    Button("Close tab") { actions.tabs.closeSelected() }
                        .keyboardShortcut("k", modifiers: [.command, .option])
                } else {
                    Button("Reopen pinned tab") { actions.tabs.reopenPin() }
                        .keyboardShortcut("t", modifiers: [.command, .shift])
                }
                if let browser = actions.browser, browser.phase == .ready {
                    Button("Edit address", action: actions.edit).keyboardShortcut("l")
                    Button("Back") { browser.perform(.back) }
                        .disabled(!browser.navigation.canGoBack)
                        .keyboardShortcut(.leftArrow, modifiers: [.option, .command])
                    Button("Forward") { browser.perform(.forward) }
                        .disabled(!browser.navigation.canGoForward)
                        .keyboardShortcut(.rightArrow, modifiers: [.option, .command])
                    LoadControl(model: browser)
                    if browser.navigation.scriptSite != nil {
                        Button("Website JavaScript") { browser.navigation.showingScripts.toggle() }
                            .keyboardShortcut("j", modifiers: [.option, .command])
                    }
                }
            }
        }
    }
}
