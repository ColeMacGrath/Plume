import SwiftUI

/// A decorative folded wing above the tide for Settings and recovery pages.
struct Coast: View {
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        Canvas { context, _ in
            context.fill(Path(ellipseIn: CGRect(x: 48, y: 22, width: 80, height: 80)), with: .color(Theme.sun))
            var mist = Path()
            mist.move(to: CGPoint(x: 6, y: 88))
            mist.addCurve(to: CGPoint(x: 119, y: 66), control1: CGPoint(x: 24, y: 45), control2: CGPoint(x: 83, y: 74))
            mist.addCurve(
                to: CGPoint(x: 242, y: 80), control1: CGPoint(x: 187, y: 46), control2: CGPoint(x: 213, y: 23))
            mist.addCurve(
                to: CGPoint(x: 122, y: 114), control1: CGPoint(x: 264, y: 126), control2: CGPoint(x: 170, y: 134))
            mist.addCurve(to: CGPoint(x: 6, y: 88), control1: CGPoint(x: 76, y: 99), control2: CGPoint(x: 0, y: 137))
            mist.closeSubpath()
            context.fill(mist, with: .color(theme.accent.opacity(0.18)))
            var tide = Path()
            tide.move(to: CGPoint(x: 10, y: 95))
            tide.addCurve(
                to: CGPoint(x: 177, y: 75), control1: CGPoint(x: 56, y: 49), control2: CGPoint(x: 103, y: 119))
            tide.addCurve(
                to: CGPoint(x: 246, y: 93), control1: CGPoint(x: 208, y: 57), control2: CGPoint(x: 243, y: 68))
            tide.addCurve(
                to: CGPoint(x: 114, y: 120), control1: CGPoint(x: 217, y: 124), control2: CGPoint(x: 167, y: 116))
            tide.addCurve(to: CGPoint(x: 10, y: 95), control1: CGPoint(x: 54, y: 124), control2: CGPoint(x: 27, y: 116))
            tide.closeSubpath()
            context.fill(tide, with: .color(theme.accent.opacity(0.38)))
            var shore = Path()
            shore.move(to: CGPoint(x: 16, y: 102))
            shore.addCurve(
                to: CGPoint(x: 249, y: 90), control1: CGPoint(x: 77, y: 77), control2: CGPoint(x: 140, y: 130))
            shore.addCurve(
                to: CGPoint(x: 16, y: 102), control1: CGPoint(x: 225, y: 124), control2: CGPoint(x: 65, y: 145))
            shore.closeSubpath()
            context.fill(shore, with: .color(theme.accent.opacity(0.72)))
            var wing = Path()
            wing.move(to: CGPoint(x: 60, y: 48))
            wing.addLine(to: CGPoint(x: 121, y: 60))
            wing.addLine(to: CGPoint(x: 195, y: 13))
            wing.addLine(to: CGPoint(x: 132, y: 87))
            wing.addLine(to: CGPoint(x: 113, y: 72))
            wing.closeSubpath()
            context.fill(wing, with: .color(theme.accent))
            var tip = Path()
            tip.move(to: CGPoint(x: 86, y: 21))
            tip.addLine(to: CGPoint(x: 121, y: 60))
            tip.addLine(to: CGPoint(x: 158, y: 36))
            tip.addLine(to: CGPoint(x: 128, y: 48))
            tip.closeSubpath()
            context.fill(tip, with: .color(theme.accent.opacity(0.6)))
            var fold = Path()
            fold.move(to: CGPoint(x: 113, y: 72))
            fold.addLine(to: CGPoint(x: 195, y: 13))
            fold.addLine(to: CGPoint(x: 126, y: 76))
            fold.addLine(to: CGPoint(x: 114, y: 88))
            fold.closeSubpath()
            context.fill(fold, with: .color(theme.ink))
        }
        .frame(width: Theme.coast.width, height: Theme.coast.height)
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview { Coast() }
#endif
