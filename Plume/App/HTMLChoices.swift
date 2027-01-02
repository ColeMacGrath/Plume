import SwiftUI

/// The choices for one local document, in the Mac sheet or the touch question card.
struct HTMLChoices: View {
    /// The document that owns the review and checks its answer.
    let page: LocalHTMLPage

    @State private var rights = HTMLRights()
    @State private var project = false
    @FocusState private var cancelling: Bool

    var body: some View {
        let review = page.reviewID
        VStack(alignment: .leading, spacing: Theme.space) {
            Label("File permissions", systemImage: "lock.shield").font(.headline).accessibilityAddTraits(.isHeader)
            Text(verbatim: page.name).lineLimit(2).truncationMode(.middle)
            Toggle("Allow JavaScript", isOn: $rights.scripts)
            #if PLUME_STORE
                if rights.scripts {
                    Text("WebGL, WebAssembly and calls stay off in local files.").font(.callout)
                }
            #endif
            Toggle("Allow internet access", isOn: $rights.network)
            if let folder = page.folder {
                Text(verbatim: folder.path(percentEncoded: false)).font(.callout).textSelection(.enabled)
                Toggle("Read related files in this folder", isOn: $rights.assets)
                if page.permissions != nil {
                    Toggle("Remember for all HTML files in this project", isOn: $project)
                    if project { Text("Includes subfolders and HTML files added later.") }
                }
                if rights.network && rights.assets {
                    Label(
                        "This page could send private project files over the internet.",
                        systemImage: "exclamationmark.triangle")
                }
            } else {
                #if os(macOS)
                    Button("Choose project folder…", action: chooseFolder)
                #else
                    Button(action: chooseFolder) {
                        Label("Choose project folder…", systemImage: "folder.badge.plus")
                            .labelReservedIconWidth(28)
                            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    }
                #endif
            }
            if page.wrongFolder {
                Text("Couldn’t verify this permission. Choose the folder again or allow once.")
            } else if let trouble = page.permissions?.trouble, trouble != .unremoved {
                Text("Couldn’t save this permission. Try again or allow once.")
            }
            QuestionActions {
                Button("Cancel") { page.reviewing = false }.keyboardShortcut(.cancelAction).focused($cancelling)
                #if os(macOS)
                    Spacer()
                #endif
                Button("Allow Once") {
                    Task { [rights] in
                        guard review == page.reviewID else { return }
                        await page.approve(rights, remember: false, project: false)
                    }
                }
                .agrees()
                if let permissions = page.permissions {
                    Button(project ? "Remember Project" : "Remember File") {
                        Task { [rights, project] in
                            guard review == page.reviewID else { return }
                            await page.approve(rights, remember: true, project: project)
                        }
                    }
                    .disabled(permissions.saving)
                    .agrees()
                }
            }
        }
        .defaultFocus($cancelling, true)
        .onAppear {
            rights = page.rights; project = false
        }
    }

    private func chooseFolder() {
        guard page.reviewing else { return }
        page.reviewing = false
        page.choosing = true
    }
}

#if DEBUG
    #Preview {
        if let file = LocalHTML(URL(filePath: "/Example.html")) {
            HTMLChoices(page: LocalHTMLPage(file: file) { _ in })
        }
    }
#endif
