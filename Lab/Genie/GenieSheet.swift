import SwiftUI

/// The sheet between the icon and its place, for as long as there is a flight.
///
/// Only this view redraws for each frame.
struct GenieSheet: View {
    /// The experiment it draws.
    let model: GenieModel
    /// Where the site's icon is.
    let icon: CGRect

    @Environment(\.displayScale) private var scale

    var body: some View {
        if let flight = model.flight, let site = model.site {
            let (size, tuning, picture) = (model.size, model.tuning, model.sheetPicture)
            TimelineView(.animation(paused: !model.isMoving)) { context in
                let progress = model.isMoving ? flight.progress(at: context.date) : flight.to
                let shape = GenieShape(progress: progress, icon: icon, size: size, tuning: tuning)
                ZStack(alignment: .topLeading) {
                    GenieSheetContent(site: site, picture: picture)
                        .frame(width: size.width, height: size.height)
                        .layerEffect(
                            Self.shader(shape, size: size, tuning: tuning, scale: scale), maxSampleOffset: size)
                    GenieIcon(site: site, side: icon.width)
                        .opacity(shape.iconOpacity)
                        .offset(x: icon.minX, y: icon.minY)
                }
            }
            .opacity(model.sheetOpacity)
            .accessibilityHidden(true)
        }
    }

    /// The shader that draws one moment of the sheet.
    static func shader(_ shape: GenieShape, size: CGSize, tuning: GenieTuning, scale: Double) -> Shader {
        ShaderLibrary.genie(
            .float2(size), .float4(shape.top, shape.bottom, shape.neck, shape.pull), .float2(shape.left, shape.right),
            .float(tuning.bend), .float(shape.shadow), .float(shape.opacity), .float(scale)
        )
    }
}

/// What is on the sheet: the page's picture, or the site's color and symbol when there is no picture yet.
struct GenieSheetContent: View {
    /// The site that opens.
    let site: GenieSite
    /// The picture of its page.
    let picture: CGImage?

    var body: some View {
        if let picture {
            Image(decorative: picture, scale: 1).resizable()
        } else {
            ZStack {
                site.color
                Image(systemName: site.symbol)
                    .font(.system(size: 64, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            // Into one picture. Otherwise the shader runs for the color and the symbol separately, and each gets a shadow.
            .drawingGroup()
        }
    }
}

extension GenieShape {
    /// A sheet that fills its place, for compiling the shader before the first flight.
    static let resting = GenieShape(
        progress: 1, icon: CGRect(x: 0, y: 0, width: 62, height: 62), size: CGSize(width: 1072, height: 816),
        tuning: GenieTuning())
}
