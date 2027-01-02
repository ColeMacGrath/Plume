import SwiftUI

/// The feather game, in its own window on the Mac and over the whole screen on iPhone and iPad.
///
/// A finger or a pointer sends the flock to its own place, and the arrow keys push it. All of them work at any time.
struct GameView: View {
    /// Whether the game and the best score stay on the device.
    let mode: GameMode
    /// Leaves the game.
    let close: () -> Void
    @State private var model = GameModel()
    @State private var renderer: FlockRenderer?
    @State private var hasFailed = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var isCalm
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        FlockWindowReader { field in
            ZStack {
                if let renderer {
                    FlockCanvas(renderer: renderer, field: field, isPlaying: model.isMoving)
                        .accessibilityHidden(true)
                }
                // The lane slider only responds while playing. Keep focus on the card while waiting.
                if model.isPlaying {
                    FlockTouchArea(model: model, field: field)
                }
                VStack(spacing: 0) {
                    FlockHeader(model: model, close: close)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .frame(maxWidth: 720)
                    FlockCard(model: model, hasFailed: hasFailed, close: close)
                        .padding(16)
                        .frame(width: field.card.width)
                        .frame(maxHeight: .infinity)
                        .offset(x: field.card.midX - field.panel.midX)
                }
                .frame(width: field.panel.width, height: field.panel.height, alignment: .top)
                .position(x: field.panel.midX, y: field.panel.midY)
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, "a", "d"], phases: .all, action: push)
        .onKeyPress(keys: [.space, .return], phases: .down) { _ in
            guard renderer != nil else { return .ignored }
            model.toggle()
            return .handled
        }
        .onKeyPress(.escape) {
            if model.isPlaying { model.pause() } else { close() }
            return .handled
        }
        .modifier(FlockFeedback(model: model))
        .onChange(of: isCalm, initial: true) { _, isCalm in model.isCalm = isCalm }
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.pause() } }
        .onChange(of: appearsActive) { _, isActive in if !isActive { model.pause() } }
        .onChange(of: isFocused) { _, isFocused in if !isFocused { model.push = 0 } }
        .onAppear { model.restore(from: mode == .saved ? FlockStore(defaults: .standard) : nil) }
        .onDisappear { model.pause() }
        .task {
            isFocused = true
            guard renderer == nil else { return }
            do throws(FlockFailure) {
                renderer = try await FlockRenderer(model: model)
            } catch {
                hasFailed = true
            }
        }
    }

    /// Follows a direction key from the moment it goes down until it comes up.
    private func push(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        let direction: Float = press.key == .leftArrow || press.key == "a" ? -1 : 1
        if press.phase == .up {
            // The other key may already be down.
            if model.push == direction { model.push = 0 }
        } else if model.isPlaying {
            model.push = direction
        }
        return .handled
    }
}

#if DEBUG
    #Preview("Light") { GameView(mode: .forgotten) {}.preferredColorScheme(.light) }
    #Preview("Dark") { GameView(mode: .forgotten) {}.preferredColorScheme(.dark) }
#endif
