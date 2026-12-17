import SwiftUI

/// Step 1.3 window: compares every public macOS 26 option for the smoked-glass sidebar and clear start page.
///
/// Launch arguments:
/// - `-lab-surface-mode sidebar|startPage|fullWindow`
/// - `-lab-backdrop desktop|busy|bright|dark`
/// - `-lab-sidebar <SidebarSurfaceOption>`
/// - `-lab-startpage <StartPageSurfaceOption>`
/// - `-lab-full-content startPage|website`
/// - `-lab-page-tint YES|NO`
/// - `-lab-readable-tint YES|NO`
/// - `-lab-reduce-transparency YES|NO`
/// - `-lab-surface-bench sidebar:<option>|start:<option>` (isolated single-surface window for GPU measurement)
struct SurfacesView: View {
    @State private var model = SurfacesModel()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        Group {
            if let target = model.benchmarkTarget {
                SingleSurfaceBenchmarkView(
                    target: target,
                    isDark: isDark,
                    showPageTint: model.showPageTint,
                    reduceTransparency: model.reduceTransparency)
            } else {
                VStack(spacing: 0) {
                    SurfacesControlBar(model: model, isDark: isDark)
                    SurfacesContentArea(
                        mode: model.mode,
                        selectedSidebar: model.selectedSidebar,
                        selectedStartPage: model.selectedStartPage,
                        fullWindowContent: model.fullWindowContent,
                        isDark: isDark,
                        showPageTint: model.showPageTint,
                        reduceTransparency: model.reduceTransparency)
                }
            }
        }
        .environment(\.usesReadableTint, model.usesReadableTint)
        .background {
            WindowTransparencyBridge(
                backdrop: model.backdrop,
                isDark: isDark,
                reduceTransparency: model.reduceTransparency)
        }
        .onChange(of: systemReduceTransparency, initial: true) {
            model.syncSystemReduceTransparency(systemReduceTransparency)
        }
        .ignoresSafeArea()
    }
}

/// Offers the same choices as named radio buttons when the Mac popup lacks an accessibility action.
private struct SurfaceChoices<Choice: CaseIterable & Identifiable & Hashable>: View
where Choice.AllCases: RandomAccessCollection {
    let label: LocalizedStringKey
    @Binding var selection: Choice
    let title: KeyPath<Choice, String>

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(Choice.allCases) { choice in
                Text(verbatim: choice[keyPath: title]).tag(choice)
            }
        }
        .accessibilityRepresentation {
            Picker(label, selection: $selection) {
                ForEach(Choice.allCases) { choice in
                    Text(verbatim: choice[keyPath: title]).tag(choice)
                }
            }
            .pickerStyle(.radioGroup)
        }
        .labelsHidden()
    }
}

/// Top control strip for switching comparison mode, backdrop, page tint, and Reduce Transparency.
private struct SurfacesControlBar: View {
    @Bindable var model: SurfacesModel
    let isDark: Bool

    private var showsPageTintControl: Bool {
        model.mode == .sidebar || (model.mode == .fullWindow && model.fullWindowContent == .website)
    }

    private var showsReadableTintControl: Bool {
        model.mode == .startPage || (model.mode == .fullWindow && model.fullWindowContent == .startPage)
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                Spacer().frame(width: 68)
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

/// Switches between the sidebar grid, start-page grid, and full-window preview.
private struct SurfacesContentArea: View {
    let mode: SurfaceMode
    let selectedSidebar: SidebarSurfaceOption
    let selectedStartPage: StartPageSurfaceOption
    let fullWindowContent: FullWindowContent
    let isDark: Bool
    let showPageTint: Bool
    let reduceTransparency: Bool

    var body: some View {
        switch mode {
        case .sidebar:
            SidebarComparisonStrip(
                isDark: isDark,
                showPageTint: showPageTint,
                reduceTransparency: reduceTransparency)
        case .startPage:
            StartPageComparisonGrid(
                isDark: isDark,
                reduceTransparency: reduceTransparency)
        case .fullWindow:
            FullWindowSurfacePreview(
                sidebarOption: selectedSidebar,
                startPageOption: selectedStartPage,
                content: fullWindowContent,
                isDark: isDark,
                showPageTint: showPageTint,
                reduceTransparency: reduceTransparency)
        }
    }
}

/// Shows all six public sidebar options side by side over the same behind-window backdrop.
private struct SidebarComparisonStrip: View {
    let isDark: Bool
    let showPageTint: Bool
    let reduceTransparency: Bool

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            GlassEffectContainer(spacing: 0) {
                HStack(spacing: 12) {
                    ForEach(SidebarSurfaceOption.allCases) { option in
                        SidebarSampleView(
                            option: option,
                            isDark: isDark,
                            showPageTint: showPageTint,
                            hasActiveWebsite: true,
                            reduceTransparency: reduceTransparency,
                            cornerRadius: 16,
                            showCaption: true,
                            showWindowDots: true
                        )
                        .frame(width: 248)
                    }
                }
                .padding(16)
            }
            .frame(minHeight: 740)
        }
        .scrollIndicators(.visible)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shows all six public start-page options in a scrollable 3 × 2 grid over the same behind-window backdrop.
private struct StartPageComparisonGrid: View {
    let isDark: Bool
    let reduceTransparency: Bool

    private static let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    var body: some View {
        ScrollView(.vertical) {
            GlassEffectContainer(spacing: 0) {
                LazyVGrid(columns: Self.columns, spacing: 14) {
                    ForEach(StartPageSurfaceOption.allCases) { option in
                        StartPageSampleView(
                            option: option,
                            isDark: isDark,
                            reduceTransparency: reduceTransparency,
                            compact: true,
                            cornerRadius: 16
                        )
                        .frame(height: 360)
                    }
                }
                .padding(16)
            }
        }
        .scrollIndicators(.visible)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shows one sidebar option paired with the start page or website at Plume's real 248 pt sidebar width.
private struct FullWindowSurfacePreview: View {
    let sidebarOption: SidebarSurfaceOption
    let startPageOption: StartPageSurfaceOption
    let content: FullWindowContent
    let isDark: Bool
    let showPageTint: Bool
    let reduceTransparency: Bool

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 0) {
                SidebarSampleView(
                    option: sidebarOption,
                    isDark: isDark,
                    showPageTint: showPageTint && content == .website,
                    hasActiveWebsite: content == .website,
                    reduceTransparency: reduceTransparency,
                    cornerRadius: 0,
                    showCaption: false,
                    showWindowDots: false
                )
                .frame(width: 248)
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(SurfacePalette.thinLine(dark: isDark))
                        .frame(width: 1)
                }

                switch content {
                case .startPage:
                    StartPageSampleView(
                        option: startPageOption,
                        isDark: isDark,
                        reduceTransparency: reduceTransparency,
                        compact: false,
                        cornerRadius: 0)
                case .website:
                    ArticleSamplePane(isDark: isDark)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Fills the whole window with a single surface option for isolated GPU measurement.
private struct SingleSurfaceBenchmarkView: View {
    let target: SurfacesModel.BenchmarkTarget
    let isDark: Bool
    let showPageTint: Bool
    let reduceTransparency: Bool

    var body: some View {
        switch target {
        case .sidebar(let option):
            SidebarSurface(
                option: option, isDark: isDark, showPageTint: showPageTint, reduceTransparency: reduceTransparency,
                cornerRadius: 0
            ) { Color.clear }
            .ignoresSafeArea()
        case .startPage(let option):
            StartPageSurface(
                option: option, isDark: isDark, reduceTransparency: reduceTransparency, cornerRadius: 0
            ) { Color.clear }
            .ignoresSafeArea()
        }
    }
}

#Preview("Sidebar options (dark)", traits: .fixedLayout(width: 1580, height: 816)) {
    SurfacesView().preferredColorScheme(.dark)
}

#Preview("Sidebar options (light)", traits: .fixedLayout(width: 1580, height: 816)) {
    SurfacesView().preferredColorScheme(.light)
}
