import SwiftUI

/// A question of the page on screen.
///
/// The button that names the site has become the question.
struct AskedQuestion: View {
    /// The window.
    let stage: Stage

    var body: some View {
        let tab = stage.browser.tab
        if let file = tab.file, let review = file.reviewID {
            QuestionCard(inset: 20) { HTMLChoices(page: file) }
                .id(review)
                .accessibilityAction(.escape) { if file.reviewID == review { file.reviewing = false } }
        } else if let page = tab.page {
            let permissions = stage.browser.sessions.permissions
            if !stage.browser.space.isPrivate, let prompt = permissions.prompt(for: page) {
                QuestionCard { DeviceQuestion(model: permissions, page: page, prompt: prompt) }.id(prompt.id)
            } else {
                PagePanel(page: page) { stage.newTab($0, from: stage.frame(.main).center) }
            }
        }
    }
}

extension Stage {
    /// Whether a page waits for an answer.
    ///
    /// - Parameter tab: The tab.
    /// - Returns: True only while the tab is on screen, since a hidden page can’t ask.
    func isAsking(_ tab: TouchTab) -> Bool {
        if let file = tab.file { return file.reviewing }
        guard let page = tab.page else { return false }
        let panels = page.panels
        return panels.question != nil || panels.popup != nil || panels.heldApp != nil
            || !browser.space.isPrivate && browser.sessions.permissions.prompt(for: page) != nil
    }
}

#if DEBUG
    #Preview {
        TouchPreview { AskedQuestion(stage: $0) }
    }
#endif
