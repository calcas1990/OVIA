import SwiftUI

/// Single continuous speech-bubble outline with a softly curved, rounded-tip pointer arrow.
/// The arrow glides smoothly via `animatableData` without seams or double shadows.
struct QuickPanelShape: Shape {
    let edge: DockSide
    var tip: CGFloat
    var cornerRadius: CGFloat = QuickPanelPositioner.cornerRadius
    var arrowWidth: CGFloat = QuickPanelPositioner.arrowWidth
    var arrowHeight: CGFloat = QuickPanelPositioner.arrowHeight

    var animatableData: CGFloat {
        get { tip }
        set { tip = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let halfW = arrowWidth * 0.5
        let ah = arrowHeight
        let tipRound: CGFloat = 2.5

        var body = rect
        switch edge {
        case .bottom:
            body.size.height = max(0, rect.height - ah)
        case .left:
            body.origin.x = rect.minX + ah
            body.size.width = max(0, rect.width - ah)
        case .right:
            body.size.width = max(0, rect.width - ah)
        }

        let r = min(cornerRadius, min(body.width, body.height) * 0.5)
        let minX = body.minX, maxX = body.maxX
        let minY = body.minY, maxY = body.maxY

        var p = Path()

        switch edge {
        case .bottom:
            let safeMin = minX + r + halfW + 2
            let safeMax = maxX - r - halfW - 2
            let tx = safeMax > safeMin ? min(max(tip, safeMin), safeMax) : body.midX

            // Start top-left corner after curve
            p.move(to: CGPoint(x: minX + r, y: minY))
            p.addLine(to: CGPoint(x: maxX - r, y: minY))
            p.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + r), radius: r)
            p.addLine(to: CGPoint(x: maxX, y: maxY - r))
            p.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - r, y: maxY), radius: r)
            // Bottom edge right -> arrow -> left
            p.addLine(to: CGPoint(x: tx + halfW, y: maxY))
            p.addCurve(to: CGPoint(x: tx + tipRound, y: maxY + ah - tipRound),
                       control1: CGPoint(x: tx + halfW * 0.48, y: maxY),
                       control2: CGPoint(x: tx + tipRound * 2.1, y: maxY + ah - tipRound * 0.7))
            p.addQuadCurve(to: CGPoint(x: tx - tipRound, y: maxY + ah - tipRound),
                           control: CGPoint(x: tx, y: maxY + ah + 0.5))
            p.addCurve(to: CGPoint(x: tx - halfW, y: maxY),
                       control1: CGPoint(x: tx - tipRound * 2.1, y: maxY + ah - tipRound * 0.7),
                       control2: CGPoint(x: tx - halfW * 0.48, y: maxY))
            p.addLine(to: CGPoint(x: minX + r, y: maxY))
            p.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - r), radius: r)
            p.addLine(to: CGPoint(x: minX, y: minY + r))
            p.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + r, y: minY), radius: r)

        case .left:
            let safeMin = minY + r + halfW + 2
            let safeMax = maxY - r - halfW - 2
            let ty = safeMax > safeMin ? min(max(tip, safeMin), safeMax) : body.midY

            p.move(to: CGPoint(x: minX + r, y: minY))
            p.addLine(to: CGPoint(x: maxX - r, y: minY))
            p.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + r), radius: r)
            p.addLine(to: CGPoint(x: maxX, y: maxY - r))
            p.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - r, y: maxY), radius: r)
            p.addLine(to: CGPoint(x: minX + r, y: maxY))
            p.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - r), radius: r)
            // Left edge bottom -> arrow -> top
            p.addLine(to: CGPoint(x: minX, y: ty + halfW))
            p.addCurve(to: CGPoint(x: minX - ah + tipRound, y: ty + tipRound),
                       control1: CGPoint(x: minX, y: ty + halfW * 0.48),
                       control2: CGPoint(x: minX - ah + tipRound * 0.7, y: ty + tipRound * 2.1))
            p.addQuadCurve(to: CGPoint(x: minX - ah + tipRound, y: ty - tipRound),
                           control: CGPoint(x: minX - ah - 0.5, y: ty))
            p.addCurve(to: CGPoint(x: minX, y: ty - halfW),
                       control1: CGPoint(x: minX - ah + tipRound * 0.7, y: ty - tipRound * 2.1),
                       control2: CGPoint(x: minX, y: ty - halfW * 0.48))
            p.addLine(to: CGPoint(x: minX, y: minY + r))
            p.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + r, y: minY), radius: r)

        case .right:
            let safeMin = minY + r + halfW + 2
            let safeMax = maxY - r - halfW - 2
            let ty = safeMax > safeMin ? min(max(tip, safeMin), safeMax) : body.midY

            p.move(to: CGPoint(x: minX + r, y: minY))
            p.addLine(to: CGPoint(x: maxX - r, y: minY))
            p.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + r), radius: r)
            // Right edge top -> arrow -> bottom
            p.addLine(to: CGPoint(x: maxX, y: ty - halfW))
            p.addCurve(to: CGPoint(x: maxX + ah - tipRound, y: ty - tipRound),
                       control1: CGPoint(x: maxX, y: ty - halfW * 0.48),
                       control2: CGPoint(x: maxX + ah - tipRound * 0.7, y: ty - tipRound * 2.1))
            p.addQuadCurve(to: CGPoint(x: maxX + ah - tipRound, y: ty + tipRound),
                           control: CGPoint(x: maxX + ah + 0.5, y: ty))
            p.addCurve(to: CGPoint(x: maxX, y: ty + halfW),
                       control1: CGPoint(x: maxX + ah - tipRound * 0.7, y: ty + tipRound * 2.1),
                       control2: CGPoint(x: maxX, y: ty + halfW * 0.48))
            p.addLine(to: CGPoint(x: maxX, y: maxY - r))
            p.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - r, y: maxY), radius: r)
            p.addLine(to: CGPoint(x: minX + r, y: maxY))
            p.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - r), radius: r)
            p.addLine(to: CGPoint(x: minX, y: minY + r))
            p.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + r, y: minY), radius: r)
        }

        p.closeSubpath()
        return p
    }
}
