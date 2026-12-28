import SwiftUI

#if os(macOS)
    /// A SwiftUI button with the same menu for keyboard, pointer and assistive activation.
    ///
    /// SwiftUI Menu on macOS 27.3 exposed a menu button without a press action. Hosting
    /// just its choices in a native menu keeps the activation on a regular button.
    struct ChoiceMenu<Choices: View, Caption: View>: View {
        /// The selected row in a flat list of choices, or nil for an action menu.
        var selected: Int?
        /// Builds the actions on demand, using the state at activation.
        @ViewBuilder let choices: () -> Choices
        /// The current selection or the action that opens the list.
        @ViewBuilder let label: () -> Caption

        @State private var anchor = Anchor()

        private final class Anchor {
            weak var view: Surface?
        }

        private final class Surface: NSView {
            weak var host: NSWindow?

            override func viewWillMove(toWindow newWindow: NSWindow?) {
                host = newWindow
                super.viewWillMove(toWindow: newWindow)
            }
        }

        private struct Origin: NSViewRepresentable {
            let anchor: Anchor

            func makeNSView(context: Context) -> NSView {
                let view = Surface()
                anchor.view = view
                return view
            }

            func updateNSView(_ view: NSView, context: Context) {}
        }

        var body: some View {
            Button {
                guard let view = anchor.view, view.host?.isKeyWindow == true else { return }
                let menu = NSHostingMenu(rootView: choices())
                var item: NSMenuItem?
                if let selected {
                    menu.update()
                    if menu.items.indices.contains(selected) {
                        item = menu.items[selected]
                        item?.state = .on
                    }
                }
                let y = item == nil ? view.bounds.minY : view.bounds.maxY
                menu.popUp(positioning: item, at: NSPoint(x: view.bounds.minX, y: y), in: view)
            } label: {
                HStack(spacing: Theme.gap) {
                    label()
                    Image(systemName: "chevron.down").imageScale(.small).accessibilityHidden(true)
                }
            }
            .background { Origin(anchor: anchor).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }
#else
    /// The system menu for a list of choices.
    struct ChoiceMenu<Choices: View, Caption: View>: View {
        /// The selected row on the Mac, where this view opens a native menu itself.
        ///
        /// The system shows it here.
        var selected: Int?
        /// Builds the actions when the menu opens.
        @ViewBuilder let choices: () -> Choices
        /// The current selection or the action that opens the list.
        @ViewBuilder let label: () -> Caption

        var body: some View {
            Menu(content: choices) {
                HStack(spacing: Theme.gap) {
                    label()
                    Image(systemName: "chevron.down").imageScale(.small).accessibilityHidden(true)
                }
            }
        }
    }
#endif
