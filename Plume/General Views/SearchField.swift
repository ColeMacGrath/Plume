import SwiftUI

/// A single editable accessibility element for search, command entry and in-page Find.
struct SearchField: NSViewRepresentable {
    /// The text owned by this tab.
    @Binding var draft: String
    /// Handles Return after text input has finished composing.
    let send: () -> Void
    /// Moves to the first pin if the shelf is available.
    let down: () -> Bool
    /// Clears the input or leaves the field.
    let cancel: () -> Void
    /// Moves up through command results, when available.
    var up: () -> Bool = { false }
    /// Whether the new control takes focus when inserted into the key window.
    var focusOnInsertion = false
    /// Whether a covered web page can still finish loading behind this field.
    var pageLoading = false
    /// Distinguishes the active search surface in the accessibility tree.
    var identifier = "startSearch"
    /// The prompt and accessible name for this search mode.
    var prompt = String(localized: "Search or enter address")
    @Environment(\.plumeTheme) private var theme

    func makeCoordinator() -> Editing { Editing(field: self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = focusOnInsertion ? CommandField(string: draft) : NSTextField(string: draft)
        let cell = SearchCell(textCell: draft)
        cell.usesSingleLineMode = true
        cell.isScrollable = true
        field.cell = cell
        field.isEditable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: Theme.dateSize, weight: .medium)
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(prompt)
        return field
    }

    func updateNSView(_ view: NSTextField, context: Context) {
        let prior = context.coordinator.field
        context.coordinator.field = self
        if prior.pageLoading && !pageLoading {
            (view as? CommandField)?.requestFocus(onlyIfVacant: true)
        }
        // AppKit owns selection and uncommitted input while the field editor is attached.
        if view.currentEditor() == nil, view.stringValue != draft { view.stringValue = draft }
        guard
            view.placeholderAttributedString == nil || prior.prompt != prompt
                || prior.theme.ink != theme.ink || prior.theme.muted != theme.muted
        else { return }
        view.textColor = NSColor(theme.ink)
        view.placeholderAttributedString = NSAttributedString(
            string: prompt,
            attributes: [
                .foregroundColor: NSColor(theme.muted),
                .font: NSFont.systemFont(ofSize: Theme.dateSize, weight: .medium),
            ])
    }

    /// Requests focus on attachment and recovers abandoned window focus after a page load.
    private final class CommandField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            requestFocus(onlyIfVacant: false)
        }

        /// Requests the field editor in the same active window after the current layout.
        ///
        /// - Parameter onlyIfVacant: Whether focus must still belong to the window itself.
        func requestFocus(onlyIfVacant: Bool) {
            guard let window = NSApplication.shared.keyWindow, let content = window.contentView,
                isDescendant(of: content)
            else { return }
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, window.isKeyWindow, let content = window.contentView,
                    isDescendant(of: content), isEnabled, !isHiddenOrHasHiddenAncestor, currentEditor() == nil
                else { return }
                guard !onlyIfVacant || window.firstResponder === window else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    /// Keeps the field editor local to this control and exposes one editable text field to VoiceOver.
    private final class SearchCell: NSTextFieldCell {
        private lazy var editor: NSTextView = {
            let editor = NSTextView(frame: .zero)
            editor.isFieldEditor = true
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.isContinuousSpellCheckingEnabled = false
            editor.isGrammarCheckingEnabled = false
            // An address or a search isn’t prose, and in a private window nothing else should read it.
            editor.writingToolsBehavior = .none
            editor.setAccessibilityElement(false)
            return editor
        }()

        override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
    }

    /// Forwards edits and respects the system's key bindings.
    final class Editing: NSObject, NSTextFieldDelegate {
        /// The latest bindings for this field.
        var field: SearchField

        /// Creates the delegate for an address field.
        ///
        /// - Parameter field: The enclosing view.
        init(field: SearchField) { self.field = field }

        func controlTextDidChange(_ notification: Notification) {
            guard let input = notification.object as? NSTextField else { return }
            field.draft = input.currentEditor()?.string ?? input.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)): return field.up()
            case #selector(NSResponder.moveDown(_:)): return field.down()
            case #selector(NSResponder.insertNewline(_:)): field.send()
            case #selector(NSResponder.cancelOperation(_:)):
                field.cancel()
                if field.draft.isEmpty && !textView.string.isEmpty { textView.string = "" }
            default: return false
            }
            return true
        }
    }
}
