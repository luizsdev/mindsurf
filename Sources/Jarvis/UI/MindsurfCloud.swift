import SwiftUI

/// The logo, traced from Resources/Brand/logo-artwork.jpg so it stays sharp at 20 pt.
/// `LivingCloud` moves the parts.
struct MindsurfCloud: View {
    enum Part: CaseIterable {
        case ring, base, left, middle, right, ribbon
    }

    let size: CGFloat
    var parts = Part.allCases
    @Environment(\.colorScheme) private var scheme

    /// Artwork pixels to points. The mark spans x 148 to 908 in the 1024 px artwork.
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: (x - 148) / 760 * size, y: (y - 227) / 760 * size)
    }

    var body: some View {
        // Thin ribbon edges disappear below about 48 pt, so small sizes get a hairline.
        let hairline: CGFloat = size < 48 ? 0.6 : 0
        // The pale arrow needs a deeper blue on light surfaces.
        let tip = scheme == .dark ? Color(hex: 0xE6F4FE) : Color(hex: 0x3E8EDD)
        ZStack {
            Color.clear
            ForEach(parts, id: \.self) { part in
                switch part {
                case .ring:
                    backRing
                        .fill(Color(hex: 0x5FAAF0))
                        .overlay(backRing.stroke(Color(hex: 0x5FAAF0), lineWidth: hairline))
                case .base: body(x: 202, y: 426, width: 619, height: 300)
                case .left: lobe(352, 576, 150)
                case .middle: lobe(499, 490, 198)
                case .right: lobe(665, 557, 156)
                case .ribbon:
                    frontRibbon
                        .fill(LinearGradient(stops: [
                            .init(color: Color(hex: 0x3F8FE0), location: 0.05),
                            .init(color: Color(hex: 0x7DBBF3), location: 0.5),
                            .init(color: tip, location: 0.95)
                        ], startPoint: .leading, endPoint: .trailing))
                        .overlay(frontRibbon.stroke(tip, lineWidth: hairline * 0.6))
                }
            }
        }
        .frame(width: size, height: size * 0.84)
        .accessibilityHidden(true)
    }

    private func body(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let origin = pt(x, y)
        let w = width / 760 * size, h = height / 760 * size
        return RoundedRectangle(cornerRadius: h / 2, style: .circular)
            .fill(LinearGradient(colors: [Color(hex: 0x62B2F8), Color(hex: 0x3787E4)], startPoint: .top, endPoint: .bottom))
            .frame(width: w, height: h)
            .position(x: origin.x + w / 2, y: origin.y + h / 2)
    }

    private func lobe(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> some View {
        let d = radius * 2 / 760 * size
        return Circle()
            .fill(RadialGradient(stops: [
                .init(color: Color(hex: 0xECF8FF), location: 0),
                .init(color: Color(hex: 0x9BD3FD), location: 0.25),
                .init(color: Color(hex: 0x55AAF8), location: 0.62),
                .init(color: Color(hex: 0x3486E6), location: 1)
            ], center: UnitPoint(x: 0.36, y: 0.14), startRadius: 0, endRadius: d * 0.92))
            .overlay {
                // Light caught inside the glass: a soft glint above, a bright edge below.
                ZStack {
                    Ellipse()
                        .fill(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .frame(width: d * 0.58, height: d * 0.34)
                        .blur(radius: d * 0.02)
                        .offset(x: -d * 0.06, y: -d * 0.29)
                    Circle().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.08), .white.opacity(0.55)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: max(0.5, d * 0.014))
                }
            }
            .frame(width: d, height: d)
            .position(pt(x, y))
    }

    /// Center lines of the orbit, used to draw it in and to run a light along it.
    var backPath: Path {
        Path { p in
            p.move(to: pt(846, 381))
            p.addCurve(to: pt(640, 302), control1: pt(795, 328), control2: pt(730, 299))
            p.addCurve(to: pt(157, 645), control1: pt(279, 340), control2: pt(156, 520))
        }
    }

    var frontPath: Path {
        Path { p in
            p.move(to: pt(156, 600))
            p.addCurve(to: pt(392, 785), control1: pt(149, 730), control2: pt(272, 785))
            p.addCurve(to: pt(856, 385), control1: pt(620, 784), control2: pt(856, 640))
        }
    }

    private var backRing: Path {
        Path { p in
            p.move(to: pt(150, 640))
            p.addCurve(to: pt(640, 296), control1: pt(148, 520), control2: pt(270, 330))
            p.addCurve(to: pt(842, 377), control1: pt(730, 292), control2: pt(800, 325))
            p.addCurve(to: pt(640, 308), control1: pt(790, 332), control2: pt(730, 306))
            p.addCurve(to: pt(165, 640), control1: pt(288, 350), control2: pt(164, 520))
            p.closeSubpath()
        }
    }

    private var frontRibbon: Path {
        Path { p in
            p.move(to: pt(150, 610))
            p.addCurve(to: pt(390, 800), control1: pt(140, 740), control2: pt(270, 800))
            p.addCurve(to: pt(880, 468), control1: pt(600, 800), control2: pt(860, 690))
            p.addLine(to: pt(907, 464))
            p.addLine(to: pt(855, 398))
            p.addLine(to: pt(815, 474))
            p.addLine(to: pt(846, 471))
            p.addCurve(to: pt(395, 770), control1: pt(840, 600), control2: pt(640, 768))
            p.addCurve(to: pt(163, 610), control1: pt(275, 770), control2: pt(158, 720))
            p.closeSubpath()
        }
    }
}
