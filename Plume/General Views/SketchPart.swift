import SwiftUI

/// One layer of a drawing with its movement, which never repeats and never starts under Reduce Motion.
struct SketchPart: View {
    /// The marks or parts to show.
    let layer: SketchLayer

    var body: some View {
        SketchContent(content: layer.content, bounds: layer.bounds)
            .opacity(layer.opacity)
            .modifier(Gaze(isActive: layer.watches))
            .modifier(Reply(answer: layer.answer, pivot: layer.answerPivot, width: layer.bounds.width))
            .modifier(Arrival(entrance: layer.entrance, pivot: layer.entrancePivot, width: layer.bounds.width))
            .layoutValue(key: SketchBounds.self, value: layer.bounds)
    }

    /// Plays the entrance once.
    private struct Arrival: ViewModifier {
        let entrance: SketchEntrance?
        let pivot: UnitPoint
        let width: CGFloat
        @Environment(\.accessibilityReduceMotion) private var isStill
        @State private var hasArrived = false

        func body(content: Content) -> some View {
            if let entrance {
                if isStill {
                    // The end of a movement can differ from the drawing, such as a light that went out.
                    content.opacity(entrance.steps.last?.motion.opacity ?? 1)
                } else {
                    content
                        .keyframeAnimator(initialValue: entrance.start, trigger: hasArrived) { part, motion in
                            part
                                .modifier(SketchPose(motion: motion, pivot: pivot, width: width))
                                .opacity(motion.opacity)
                        } keyframes: { _ in
                            KeyframeTrack {
                                LinearKeyframe(entrance.start, duration: max(entrance.delay, 0.01))
                                for step in entrance.stretches {
                                    LinearKeyframe(
                                        step.motion, duration: step.duration, timingCurve: entrance.curve)
                                }
                            }
                        }
                        .onAppear { hasArrived = true }
                }
            } else {
                content
            }
        }
    }

    /// Rehearses what the main button does while the person points at it.
    private struct Reply: ViewModifier {
        let answer: SketchLayer.Answer?
        let pivot: UnitPoint
        let width: CGFloat
        @Environment(SketchMood.self) private var mood: SketchMood?
        @Environment(\.accessibilityReduceMotion) private var isStill

        func body(content: Content) -> some View {
            if let answer {
                let motion = mood?.isRehearsing == true && !isStill ? answer.active : answer.idle
                content
                    .modifier(SketchPose(motion: motion, pivot: pivot, width: width))
                    .animation(isStill ? nil : .timingCurve(0.3, 1.4, 0.5, 1, duration: 0.5), value: motion)
            } else {
                content
            }
        }
    }

    /// Turns the pupils toward the pointer while it moves.
    private struct Gaze: ViewModifier {
        let isActive: Bool
        @Environment(SketchMood.self) private var mood: SketchMood?
        @Environment(\.accessibilityReduceMotion) private var isStill

        func body(content: Content) -> some View {
            if isActive, !isStill {
                let pointer = mood?.pointer
                content
                    .visualEffect { eyes, proxy in
                        eyes.offset(Self.glance(from: proxy.frame(in: .global), to: pointer))
                    }
                    .animation(.easeOut(duration: 0.14), value: pointer)
            } else {
                content
            }
        }

        /// Limits the glance, so a pupil never leaves its eye.
        nonisolated private static func glance(from eyes: CGRect, to pointer: CGPoint?) -> CGSize {
            guard let pointer else { return .zero }
            let x = pointer.x - eyes.midX, y = pointer.y - eyes.midY
            let distance = max(hypot(x, y), 1)
            // Both pupils together are about 38 points wide in a drawing where the glance is 2.6 points.
            let reach = eyes.width * 0.07
            return CGSize(width: x / distance * reach, height: y / distance * reach)
        }
    }
}

#if DEBUG
    #Preview { SceneDrawing(scene: .offline).padding() }
#endif
