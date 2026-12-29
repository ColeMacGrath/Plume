import SwiftUI

/// The strip's actions for VoiceOver, without the slide.
struct MainActions: View {
    /// The window.
    let stage: Stage

    var body: some View {
        if !stage.isPlus {
            Button("Site settings") { stage.open(.site) }
            Button("All tabs") { stage.openGrid() }
        }
        ForEach(stage.items(for: .main)) { item in
            Button(item.title) { stage.perform(item.action, at: stage.frame(.main).center) }
            if let further = item.further {
                Button(further.title) { stage.perform(further.action, at: stage.frame(.main).center) }
            }
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { stage in
            Menu(stage.browser.tab.title) { MainActions(stage: stage) }
        }
    }
#endif
