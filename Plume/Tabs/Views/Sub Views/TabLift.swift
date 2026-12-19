import SwiftUI

/// Follows the pointer with the full tab, then settles it over the chosen pane without stretching the page.
struct TabLift: View {
    /// The window supplying this local gesture.
    let model: TabsModel
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        if let item = model.lifted {
            GeometryReader { area in
                let frame = area.frame(in: .global)
                let width = Theme.sidebar - Theme.inset * 2
                let x = min(max(item.point.x - frame.minX, width / 2), area.size.width - width / 2)
                let y = min(max(item.point.y - frame.minY, Theme.margin), area.size.height - Theme.margin)
                let target = item.target
                let shape = RoundedRectangle(cornerRadius: target == nil ? Theme.space : Theme.cardRadius)
                HStack(spacing: Theme.gap) {
                    TabIcon(
                        badge: model.decoration(for: item.id), site: item.site,
                        artwork: model.session.tabs.first { $0.id == item.id }?.artwork)
                    Text(verbatim: item.caption).font(Theme.body.bold()).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.ink)
                .padding(.horizontal, Theme.space)
                .frame(width: width, height: Theme.address)
                .frame(width: target?.width ?? width, height: target?.height ?? Theme.address)
                .background(solid || theme.increased ? theme.surface : theme.floating, in: shape)
                .overlay { shape.strokeBorder(theme.divider, lineWidth: Theme.rule) }
                .shadow(color: theme.shadow, radius: Theme.gap, y: Theme.compact)
                .position(
                    x: target.map { $0.midX - frame.minX } ?? x,
                    y: target.map { $0.midY - frame.minY } ?? y
                )
                .opacity(target == nil ? 1 : 0)
                .animation(still ? nil : .spring(duration: Theme.slide, bounce: 0.12), value: target != nil)
                .privacySensitive()
            }
            .task(id: item.target != nil) {
                guard item.target != nil else { return }
                if !still {
                    do { try await Task.sleep(for: .seconds(Theme.slide)) } catch { return }
                }
                if model.lifted?.id == item.id, model.lifted?.target != nil { model.lifted = nil }
            }
            .onDisappear { if model.lifted?.id == item.id { model.lifted = nil } }
        }
    }
}
