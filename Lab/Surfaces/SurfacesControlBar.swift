import SwiftUI

/// Top control strip for switching comparison mode, backdrop, page tint, and Reduce Transparency.
struct SurfacesControlBar: View {
    @Bindable var model: SurfacesModel
    let isDark: Bool

    private var showsPageTintControl: Bool {
        model.mode == .sidebar || (model.mode == .fullWindow && model.fullWindowContent == .website)
    }

    private var showsReadableTintControl: Bool {
        model.mode == .startPage || (model.mode == .fullWindow && model.fullWindowContent == .startPage)
    }

    @Environment(\.previewSelection) private var previewSelection

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                Spacer().frame(width: 68)
                Button("All Previews", systemImage: "chevron.backward") { previewSelection.wrappedValue = nil }
                    .labelStyle(.iconOnly)
                    .help("All Previews")
                    .keyboardShortcut(.cancelAction)
                Picker("Surface", selection: $model.mode) {
                    ForEach(SurfaceMode.allCases) { mode in
                        Text(verbatim: mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)

                SurfaceChoices(label: "Backdrop", selection: $model.backdrop, title: \.title)
                    .frame(width: 145)

                if model.mode == .fullWindow {
                    SurfaceChoices(label: "Sidebar", selection: $model.selectedSidebar, title: \.title)
                        .frame(width: 165)

                    Picker("Content", selection: $model.fullWindowContent) {
                        ForEach(FullWindowContent.allCases) { content in
                            Text(verbatim: content.title).tag(content)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 155)

                    if model.fullWindowContent == .startPage {
                        SurfaceChoices(label: "Start page", selection: $model.selectedStartPage, title: \.title)
                            .frame(width: 165)
                    }
                }

                if showsPageTintControl {
                    Toggle(isOn: $model.showPageTint) {
                        Text(verbatim: "Page tint")
                    }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                    .toggleStyle(.checkbox)
                }

                if showsReadableTintControl {
                    Toggle(isOn: $model.usesReadableTint) {
                        Text(verbatim: "Readable tint")
                    }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .toggleStyle(.checkbox)
                }

                Toggle(isOn: $model.reduceTransparency) {
                    Text(verbatim: "Reduce Transparency")
                }
                .keyboardShortcut("t", modifiers: [.command, .option])
                .toggleStyle(.checkbox)
            }
            .padding(.horizontal, 14)
        }
        .scrollIndicators(.hidden)
        .controlSize(.small)
        .frame(height: 40)
        .background(SurfacePalette.solidSidebar(dark: isDark).opacity(model.reduceTransparency ? 1.0 : 0.92))
        .overlay(alignment: .bottom) {
            Rectangle().fill(SurfacePalette.thinLine(dark: isDark)).frame(height: 1)
        }
    }
}
