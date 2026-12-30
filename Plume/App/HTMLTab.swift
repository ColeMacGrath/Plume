import SwiftUI
import UniformTypeIdentifiers

/// Presents one file across the ordinary tab viewport, separate from website accounts.
struct HTMLTab: View {
    /// The document retained by the tab list.
    @Bindable var page: LocalHTMLPage

    @State private var rights = HTMLRights()
    @State private var project = false

    var body: some View {
        VStack(spacing: 0) {
            if page.wrongFolder {
                Text("Choose the folder that contains this HTML file.").padding(Theme.gap)
            }
            if page.failed {
                ScenePage(scene: .file, title: "Couldn’t open this HTML file") { EmptyView() }
            } else if let content = page.content {
                LocalHTMLView(content: content).id(ObjectIdentifier(content))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { page.display() }
        .onDisappear { page.hide() }
        .sheet(isPresented: $page.reviewing) {
            #if os(macOS)
                choices.frame(width: Theme.commandHeight)
            #else
                ScrollView { choices }
                    .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
                    .scrollBounceBehavior(.basedOnSize)
                    .presentationDetents([.medium, .large])
                    // Half a sheet lets the file shine through. The question must stay readable over any page.
                    .presentationBackground(.background)
            #endif
        }
        .fileImporter(isPresented: $page.choosing, allowedContentTypes: [.folder], allowsMultipleSelection: false) {
            result in
            if let choice = try? result.get().first {
                page.restrict()
                page.load(folder: choice)
                page.reviewing = true
            }
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: Theme.space) {
            Label("File permissions", systemImage: "lock.shield").font(.headline)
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
                Button("Choose project folder…") {
                    page.reviewing = false
                    page.choosing = true
                }
            }
            if page.wrongFolder {
                Text("Couldn’t verify this permission. Choose the folder again or allow once.")
            } else if let trouble = page.permissions?.trouble, trouble != .unremoved {
                Text("Couldn’t save this permission. Try again or allow once.")
            }
            HStack {
                Button("Cancel") { page.reviewing = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Allow Once") {
                    Task { await page.approve(rights, remember: false, project: false) }
                }
                .agrees()
                if let permissions = page.permissions {
                    Button(project ? "Remember Project" : "Remember File") {
                        Task { await page.approve(rights, remember: true, project: project) }
                    }
                    .disabled(permissions.saving)
                    .agrees()
                }
            }
        }
        .padding(Theme.outer)
        .delaysAnswers()
        .onAppear {
            rights = page.rights; project = false
        }
    }
}
