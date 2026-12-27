import SwiftUI

enum LucideIconName {
    case search
    case globe
    case clock
    case appWindow
    case refreshCw
    case zap
    case arrowDownCircle
    case power
    case pin
    case pinOff
    case folderOpen
    case chevronLeft
    case chevronRight
    case checkCircle
    case circle
    case xCircle
    case sparkles
    case alertTriangle
}

/// Crisp vector Lucide icons (24x24 viewBox, 2px stroke at 24px, MIT licensed) rendered natively in SwiftUI.
struct LucideIcon: View {
    let name: LucideIconName
    var size: CGFloat = 14
    /// Stroke width defined in Lucide's 24x24 coordinate space (default 2.0px at 24px), scaled proportionally to `size`.
    var lineWidth: CGFloat = 2.0

    var body: some View {
        let scaledLineWidth = lineWidth * (size / 24.0)
        LucideShape(name: name)
            .stroke(
                style: StrokeStyle(
                    lineWidth: scaledLineWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
            .frame(width: size, height: size)
    }
}

private struct LucideShape: Shape {
    let name: LucideIconName

    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0
        let scale = min(sx, sy)
        let ox = rect.minX + (rect.width - 24.0 * scale) / 2.0
        let oy = rect.minY + (rect.height - 24.0 * scale) / 2.0

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * scale, y: oy + y * scale)
        }
        func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, into p: inout Path) {
            p.addEllipse(in: CGRect(
                x: ox + (cx - r) * scale,
                y: oy + (cy - r) * scale,
                width: 2 * r * scale,
                height: 2 * r * scale
            ))
        }
        func roundRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, into p: inout Path) {
            p.addRoundedRect(
                in: CGRect(x: ox + x * scale, y: oy + y * scale, width: w * scale, height: h * scale),
                cornerSize: CGSize(width: r * scale, height: r * scale)
            )
        }

        var p = Path()
        switch name {
        case .search:
            circle(11, 11, 8, into: &p)
            p.move(to: pt(21, 21))
            p.addLine(to: pt(16.65, 16.65))

        case .globe:
            circle(12, 12, 10, into: &p)
            p.move(to: pt(2, 12))
            p.addLine(to: pt(22, 12))
            p.addEllipse(in: CGRect(x: ox + 8 * scale, y: oy + 2 * scale, width: 8 * scale, height: 20 * scale))

        case .clock:
            circle(12, 12, 10, into: &p)
            p.move(to: pt(12, 6))
            p.addLine(to: pt(12, 12))
            p.addLine(to: pt(16, 14))

        case .appWindow:
            roundRect(2, 4, 20, 16, 2, into: &p)
            p.move(to: pt(2, 8))
            p.addLine(to: pt(22, 8))
            p.move(to: pt(10, 4))
            p.addLine(to: pt(10, 8))
            p.move(to: pt(6, 4))
            p.addLine(to: pt(6, 8))

        case .refreshCw:
            // Upper arc + arrow
            p.addArc(center: pt(12, 12), radius: 9 * scale, startAngle: .degrees(190), endAngle: .degrees(345), clockwise: false)
            p.move(to: pt(21, 3))
            p.addLine(to: pt(21, 8))
            p.addLine(to: pt(16, 8))
            // Lower arc + arrow
            p.addArc(center: pt(12, 12), radius: 9 * scale, startAngle: .degrees(10), endAngle: .degrees(165), clockwise: false)
            p.move(to: pt(3, 21))
            p.addLine(to: pt(3, 16))
            p.addLine(to: pt(8, 16))

        case .zap:
            p.move(to: pt(13, 2))
            p.addLine(to: pt(4, 14))
            p.addLine(to: pt(12, 14))
            p.addLine(to: pt(11, 22))
            p.addLine(to: pt(20, 10))
            p.addLine(to: pt(12, 10))
            p.closeSubpath()

        case .arrowDownCircle:
            circle(12, 12, 10, into: &p)
            p.move(to: pt(12, 8))
            p.addLine(to: pt(12, 16))
            p.move(to: pt(8, 12))
            p.addLine(to: pt(12, 16))
            p.addLine(to: pt(16, 12))

        case .power:
            p.move(to: pt(12, 2))
            p.addLine(to: pt(12, 12))
            p.addArc(center: pt(12, 12.5), radius: 8.5 * scale, startAngle: .degrees(-50), endAngle: .degrees(230), clockwise: false)

        case .pin:
            p.move(to: pt(12, 17))
            p.addLine(to: pt(12, 22))
            p.move(to: pt(5, 17))
            p.addLine(to: pt(19, 17))
            p.addLine(to: pt(17, 13))
            p.addLine(to: pt(16, 6))
            p.addLine(to: pt(18, 3))
            p.addLine(to: pt(6, 3))
            p.addLine(to: pt(8, 6))
            p.addLine(to: pt(7, 13))
            p.closeSubpath()

        case .pinOff:
            p.move(to: pt(2, 2))
            p.addLine(to: pt(22, 22))
            p.move(to: pt(12, 17))
            p.addLine(to: pt(12, 22))
            p.move(to: pt(5, 17))
            p.addLine(to: pt(17, 17))
            p.move(to: pt(9, 3))
            p.addLine(to: pt(18, 3))
            p.addLine(to: pt(16, 6))
            p.addLine(to: pt(16.6, 11))

        case .folderOpen:
            p.move(to: pt(2, 19))
            p.addLine(to: pt(2, 6))
            p.addQuadCurve(to: pt(4, 4), control: pt(2, 4))
            p.addLine(to: pt(9, 4))
            p.addLine(to: pt(11, 7))
            p.addLine(to: pt(20, 7))
            p.addQuadCurve(to: pt(22, 9), control: pt(22, 7))
            p.addLine(to: pt(22, 11))
            p.move(to: pt(2, 19))
            p.addLine(to: pt(5, 11))
            p.addLine(to: pt(22, 11))
            p.addLine(to: pt(19, 19))
            p.closeSubpath()

        case .chevronLeft:
            p.move(to: pt(15, 18))
            p.addLine(to: pt(9, 12))
            p.addLine(to: pt(15, 6))

        case .chevronRight:
            p.move(to: pt(9, 18))
            p.addLine(to: pt(15, 12))
            p.addLine(to: pt(9, 6))

        case .checkCircle:
            circle(12, 12, 10, into: &p)
            p.move(to: pt(9, 12))
            p.addLine(to: pt(11, 14))
            p.addLine(to: pt(15, 10))

        case .circle:
            circle(12, 12, 9, into: &p)

        case .xCircle:
            circle(12, 12, 10, into: &p)
            p.move(to: pt(15, 9))
            p.addLine(to: pt(9, 15))
            p.move(to: pt(9, 9))
            p.addLine(to: pt(15, 15))

        case .sparkles:
            p.move(to: pt(12, 3))
            p.addQuadCurve(to: pt(15, 9), control: pt(13, 8))
            p.addQuadCurve(to: pt(21, 12), control: pt(16, 11))
            p.addQuadCurve(to: pt(15, 15), control: pt(16, 13))
            p.addQuadCurve(to: pt(12, 21), control: pt(13, 16))
            p.addQuadCurve(to: pt(9, 15), control: pt(11, 16))
            p.addQuadCurve(to: pt(3, 12), control: pt(8, 13))
            p.addQuadCurve(to: pt(9, 9), control: pt(8, 11))
            p.addQuadCurve(to: pt(12, 3), control: pt(11, 8))
            p.closeSubpath()

        case .alertTriangle:
            p.move(to: pt(10.29, 3.86))
            p.addLine(to: pt(1.82, 18))
            p.addQuadCurve(to: pt(3.53, 21), control: pt(1, 20))
            p.addLine(to: pt(20.47, 21))
            p.addQuadCurve(to: pt(22.18, 18), control: pt(23, 20))
            p.addLine(to: pt(13.71, 3.86))
            p.addQuadCurve(to: pt(10.29, 3.86), control: pt(12, 1.8))
            p.move(to: pt(12, 9))
            p.addLine(to: pt(12, 13))
            p.move(to: pt(12, 17))
            p.addLine(to: pt(12.01, 17))
        }
        return p
    }
}
