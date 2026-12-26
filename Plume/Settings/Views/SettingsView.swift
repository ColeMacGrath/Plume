import SwiftUI

/// The native Settings scene with a stable toolbar and one active detail.
struct SettingsView<Browser: View, Detail: View, Trailing: View>: View {
    /// Preferences shared by all windows and commands.
    @Bindable var model: SettingsModel
    /// The app’s default browser preference.
    @ViewBuilder let browser: () -> Browser
    /// Routes space-specific controls through the app.
    @ViewBuilder let detail: (SettingsModel.Pane) -> Detail
    /// Sections owned by other flows, shown at the end of General.
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.plumeTheme) private var theme
    #if !PLUME_STORE
        @State private var assistantSetup = false
    #endif
    @AppStorage("archiveUnusedAfterDays") private var archiveDays = 0
    #if !DEBUG
        @AppStorage("googlePhraseSuggestions") private var suggestions = SettingsModel.suggestsByDefault
    #endif

    var body: some View {
        TabView(selection: $model.pane) {
            SwiftUI.Tab("General", systemImage: "gearshape", value: SettingsModel.Pane.general) {
                #if PLUME_STORE
                    general
                #else
                    if assistantSetup {
                        AssistantInstructions { assistantSetup = false }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(theme.surface)
                            .onDisappear { assistantSetup = false }
                    } else {
                        general
                    }
                #endif
            }
            SwiftUI.Tab("Spaces", systemImage: "square.stack.3d.up", value: SettingsModel.Pane.spaces) { page(.spaces) }
            SwiftUI.Tab("Extensions", systemImage: "puzzlepiece.extension", value: SettingsModel.Pane.extensions) {
                page(.extensions)
            }
            SwiftUI.Tab("Links", systemImage: "link", value: SettingsModel.Pane.links) { page(.links) }
            SwiftUI.Tab("Privacy", systemImage: "hand.raised", value: SettingsModel.Pane.privacy) { page(.privacy) }
            SwiftUI.Tab("Shortcuts", systemImage: "keyboard", value: SettingsModel.Pane.shortcuts) { shortcuts }
        }
        .frame(width: Theme.settingsPane.width, height: Theme.settingsPane.height)
        .tint(theme.accent)
        .toolbar(removing: .title)
    }

    @ViewBuilder private func page(_ pane: SettingsModel.Pane) -> some View {
        if model.pane == pane {
            detail(pane)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(theme.surface)
        }
    }

    private var general: some View {
        Form {
            HStack {
                Text("Plume")
                    .font(Theme.name)
                    .tracking(Theme.nameTracking)
                    .foregroundStyle(theme.ink)
                Spacer()
                Coast()
            }
            .padding(.horizontal, Theme.outer)
            .background(
                LinearGradient(
                    colors: [theme.surface, theme.accent.opacity(theme.dark ? 0.15 : 0.12)],
                    startPoint: .bottomLeading, endPoint: .topTrailing),
                in: .rect(cornerRadius: Theme.cardRadius)
            )
            .listRowBackground(Color.clear)
            browser()
            #if !PLUME_STORE
                AssistantSettings(showingSetup: $assistantSetup)
            #endif
            Section {
                #if DEBUG
                    LabeledContent("Google suggestions") { Text("Available in Release").foregroundStyle(theme.muted) }
                #else
                    Toggle("Google suggestions", isOn: $suggestions).toggleStyle(.switch)
                #endif
            } footer: {
                Text(
                    "Only the ordinary Command Bar sends eligible phrases to Google, and only when Google is the default."
                ).font(.callout)
                    .foregroundStyle(theme.ink)
            }
            SearchSettings()
            Section("Start Page") {
                Picker("Shelf icon size", selection: $model.shelfSize) {
                    Text("Small").tag(SettingsModel.ShelfSize.small)
                    Text("Standard").tag(SettingsModel.ShelfSize.standard)
                    Text("Large").tag(SettingsModel.ShelfSize.large)
                }
                .accessibilityIdentifier("shelfSize")
                Picker("Shelf magnification", selection: $model.shelfMagnification) {
                    Text("Off").tag(SettingsModel.ShelfMagnification.off)
                    Text("Standard").tag(SettingsModel.ShelfMagnification.standard)
                    Text("Strong").tag(SettingsModel.ShelfMagnification.strong)
                }
                .accessibilityIdentifier("shelfMagnification")
            }
            Section { SplitGapToggle() }
            #if !PLUME_STORE
                Section {
                    Toggle("Extra tracking protection", isOn: $model.ordinaryExtraTracking)
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("ordinaryExtraTracking")
                } footer: {
                    Text(
                        "Requests additional WebKit tracking protection for ordinary HTTPS pages. Site choices still apply. Reload open pages to use the new default."
                    )
                    .font(.callout)
                    .foregroundStyle(theme.ink)
                }
            #endif
            Section {
                let choices = Picker("Archive sleeping tabs after", selection: $archiveDays) {
                    Text("Never").tag(0)
                    ForEach([7, 14, 30, 90], id: \.self) { days in Text("\(days) days").tag(days) }
                }
                choices.accessibilityRepresentation { choices.pickerStyle(.radioGroup) }
            } footer: {
                Text("Applies to all ordinary spaces. Restore tabs from Library → Archived tabs.").font(.callout)
                    .foregroundStyle(theme.ink)
            }
            trailing()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(theme.surface)
    }

    private var shortcuts: some View {
        Form {
            Section {
                ForEach(Shortcut.allCases, id: \.self) { command in
                    LabeledContent(command.label) {
                        ChoiceMenu(selected: model[command] ? 1 : 0) {
                            ForEach([false, true], id: \.self) { alternative in
                                Button {
                                    model[command] = alternative
                                } label: {
                                    Text(verbatim: command.binding(alternative).title)
                                }
                            }
                        } label: {
                            Text(verbatim: command.binding(model[command]).title)
                        }
                        .accessibilityLabel(Text(command.label))
                        .accessibilityValue(Text(verbatim: command.binding(model[command]).title))
                        .accessibilityIdentifier(command.rawValue)
                    }
                }
            } header: {
                Label("Keyboard shortcuts", systemImage: "keyboard")
            } footer: {
                Text(
                    "Command-W closes the current tab. After the last page, press it again on Start to close the window. Shift-Command-W closes the whole window."
                )
                .foregroundStyle(theme.muted)
            }
            Button("Restore Standard Shortcuts", action: model.reset)
                .disabled(!model.customized)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(theme.surface)
    }
}
