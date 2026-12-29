import UIKit

// MARK: - Knob

final class KnobView: UIView {
    let index: Int
    var palette: BoardPalette = .day { didSet { setNeedsDisplay() } }
    var unit: CGFloat = KeyboardLayout.unit { didSet { setNeedsDisplay() } }
    var value: Float = 0.5 {
        didSet {
            if abs(oldValue - value) > 0.0005 { setNeedsDisplay() }
        }
    }

    init(index: Int) {
        self.index = index
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = 0.258 * unit
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let baseColor = palette.knobColors[index]
        let highlight = palette.knobHighlights[index]
        let shadow = palette.knobShadows[index]

        // Shadow under the cap.
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: 0.04 * unit),
            blur: 0.055 * unit,
            color: UIColor.black.withAlphaComponent(0.42).cgColor
        )
        context.setFillColor(baseColor.cgColor)
        context.addEllipse(in: circle)
        context.fillPath()
        context.restoreGState()

        // Glossy cap.
        context.saveGState()
        context.addEllipse(in: circle)
        context.clip()
        let colors = [highlight.cgColor, baseColor.cgColor, shadow.cgColor] as CFArray
        let locations: [CGFloat] = [0, 0.52, 1]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) {
            let start = CGPoint(x: center.x - radius * 0.34, y: center.y - radius * 0.38)
            context.drawRadialGradient(
                gradient,
                startCenter: start, startRadius: 0,
                endCenter: center, endRadius: radius * 1.12,
                options: [.drawsAfterEndLocation]
            )
        }
        context.restoreGState()

        // Dimple, rotated by the knob value (-140° to +140° from the top).
        let angle = CGFloat(Double(value - 0.5) * 4.9)
        let dimpleCenter = CGPoint(
            x: center.x + 0.155 * unit * sin(angle),
            y: center.y - 0.155 * unit * cos(angle)
        )
        let dimpleRadius = 0.027 * unit
        let dimpleRect = CGRect(
            x: dimpleCenter.x - dimpleRadius, y: dimpleCenter.y - dimpleRadius,
            width: dimpleRadius * 2, height: dimpleRadius * 2
        )
        context.setFillColor(shadow.darker(0.25).withAlphaComponent(0.82).cgColor)
        context.fillEllipse(in: dimpleRect)
        context.setFillColor(UIColor.white.withAlphaComponent(0.16).cgColor)
        context.fillEllipse(in: dimpleRect.offsetBy(dx: 0.008 * unit, dy: 0.009 * unit))

        // Fine rim.
        context.setStrokeColor(UIColor.black.withAlphaComponent(0.28).cgColor)
        context.setLineWidth(max(0.55, 0.009 * unit))
        context.strokeEllipse(in: circle.insetBy(dx: 0.004 * unit, dy: 0.004 * unit))
    }
}

// MARK: - Board chrome

final class BoardBackgroundView: UIView {
    var palette: BoardPalette = .day { didSet { setNeedsDisplay() } }
    var roundsTopCorners: Bool = true { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), bounds.width > 0 else { return }
        let scale = bounds.width / KeyboardLayout.boardWidth
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        drawBoard(in: context)
        context.restoreGState()
    }

    private func drawBoard(in context: CGContext) {
        let boardRect = CGRect(x: 0, y: 0, width: KeyboardLayout.boardWidth, height: KeyboardLayout.boardHeight)

        // 1. Tray backdrop.
        let trayPath: UIBezierPath
        if roundsTopCorners {
            trayPath = UIBezierPath(
                roundedRect: boardRect,
                byRoundingCorners: [.topLeft, .topRight],
                cornerRadii: CGSize(width: KeyboardLayout.trayCornerRadius, height: KeyboardLayout.trayCornerRadius)
            )
        } else {
            trayPath = UIBezierPath(rect: boardRect)
        }
        palette.tray.setFill()
        trayPath.fill()

        // 2. Metal case with a soft shadow.
        let caseRect = KeyboardLayout.caseRect
        let casePath = UIBezierPath(roundedRect: caseRect, cornerRadius: 12)
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: 5),
            blur: 10,
            color: UIColor.black.withAlphaComponent(palette.appearance == .night ? 0.55 : 0.28).cgColor
        )
        palette.metalBottom.setFill()
        casePath.fill()
        context.restoreGState()

        context.saveGState()
        context.addPath(casePath.cgPath)
        context.clip()
        drawLinearGradient(
            in: context,
            colors: [palette.metalTop, palette.metalTop.mixed(with: palette.metalBottom, amount: 0.55), palette.metalBottom],
            locations: [0, 0.52, 1],
            from: CGPoint(x: caseRect.midX, y: caseRect.minY),
            to: CGPoint(x: caseRect.midX, y: caseRect.maxY)
        )

        // Brushed metal micro-lines.
        context.setLineWidth(0.45)
        for i in 0..<28 {
            let y = caseRect.minY + CGFloat(i) * 9.3 + 2.0
            let alpha: CGFloat = i % 3 == 0 ? 0.075 : 0.035
            context.setStrokeColor((i % 2 == 0 ? UIColor.white : UIColor.black).withAlphaComponent(alpha).cgColor)
            context.move(to: CGPoint(x: caseRect.minX, y: y))
            context.addLine(to: CGPoint(x: caseRect.maxX, y: y + 0.35))
            context.strokePath()
        }

        // Top highlight and soft bottom shade.
        drawLinearGradient(
            in: context,
            colors: [UIColor.white.withAlphaComponent(0.52), UIColor.white.withAlphaComponent(0)],
            locations: [0, 1],
            from: CGPoint(x: caseRect.midX, y: caseRect.minY),
            to: CGPoint(x: caseRect.midX, y: caseRect.minY + 7)
        )
        drawLinearGradient(
            in: context,
            colors: [UIColor.black.withAlphaComponent(0), palette.metalInnerEdge.withAlphaComponent(0.42)],
            locations: [0, 1],
            from: CGPoint(x: caseRect.midX, y: caseRect.maxY - 9),
            to: CGPoint(x: caseRect.midX, y: caseRect.maxY)
        )
        context.restoreGState()

        // Metal edge lines.
        context.saveGState()
        context.setLineWidth(0.8)
        context.setStrokeColor(palette.metalEdge.withAlphaComponent(0.9).cgColor)
        context.addPath(casePath.cgPath)
        context.strokePath()
        let innerPath = UIBezierPath(roundedRect: caseRect.insetBy(dx: 1.2, dy: 1.2), cornerRadius: 10.8)
        context.setLineWidth(0.7)
        context.setStrokeColor(palette.metalInnerEdge.withAlphaComponent(0.55).cgColor)
        context.addPath(innerPath.cgPath)
        context.strokePath()
        context.restoreGState()

        // 3. Dark key well.
        let field = CGRect(
            x: KeyboardLayout.fieldOrigin.x,
            y: KeyboardLayout.fieldOrigin.y,
            width: KeyboardLayout.fieldSize.width,
            height: KeyboardLayout.fieldSize.height
        )
        let wellRect = field.insetBy(dx: -1.6, dy: -1.6)
        let wellPath = UIBezierPath(roundedRect: wellRect, cornerRadius: 3.2)
        palette.well.setFill()
        wellPath.fill()
        context.saveGState()
        context.addPath(wellPath.cgPath)
        context.clip()
        drawLinearGradient(
            in: context,
            colors: [palette.well.lighter(0.05), palette.well],
            locations: [0, 1],
            from: CGPoint(x: wellRect.midX, y: wellRect.minY),
            to: CGPoint(x: wellRect.midX, y: wellRect.minY + 24)
        )
        context.restoreGState()

        // 4. Tiles.
        for key in KeyboardLayout.keys {
            let tile = KeyboardLayout.tileRect(for: key)
            let tilePath = UIBezierPath(roundedRect: tile, cornerRadius: 2.1)

            switch key.kind {
            case .screen:
                palette.screenBackground.setFill()
                tilePath.fill()
                context.saveGState()
                context.addPath(tilePath.cgPath)
                context.clip()
                drawLinearGradient(
                    in: context,
                    colors: [UIColor.white.withAlphaComponent(0.05), UIColor.clear],
                    locations: [0, 1],
                    from: CGPoint(x: tile.minX, y: tile.minY),
                    to: CGPoint(x: tile.maxX, y: tile.maxY)
                )
                context.restoreGState()
                context.setStrokeColor(UIColor.white.withAlphaComponent(0.10).cgColor)
                context.setLineWidth(0.6)
                context.addPath(tilePath.cgPath)
                context.strokePath()

            case .speaker:
                drawPlasticTile(in: context, rect: tile, path: tilePath)
                drawSpeakerGrille(in: context, tile: tile)

            case .knob:
                drawPlasticTile(in: context, rect: tile, path: tilePath)
                let center = CGPoint(x: tile.midX, y: tile.midY)
                let unit = KeyboardLayout.unit
                // Recessed groove.
                let grooveRadius = 0.56 * unit
                let groove = UIBezierPath()
                groove.addArc(withCenter: center, radius: grooveRadius, startAngle: 0, endAngle: .pi * 2, clockwise: true)
                context.saveGState()
                context.setLineWidth(0.024 * unit)
                context.setStrokeColor(UIColor.black.withAlphaComponent(0.10).cgColor)
                let grooveShadow = groove.copy() as! UIBezierPath
                grooveShadow.apply(CGAffineTransform(translationX: 0, y: 0.014 * unit))
                context.addPath(grooveShadow.cgPath)
                context.strokePath()
                context.setLineWidth(0.018 * unit)
                context.setStrokeColor(palette.knobRing.withAlphaComponent(0.82).cgColor)
                context.addPath(groove.cgPath)
                context.strokePath()
                context.restoreGState()

                // White collar / dish under the coloured cap.
                let collarRadius = 0.352 * unit
                let collarRect = CGRect(
                    x: center.x - collarRadius, y: center.y - collarRadius,
                    width: collarRadius * 2, height: collarRadius * 2
                )
                context.saveGState()
                context.setShadow(offset: CGSize(width: 0, height: 0.014 * unit), blur: 0.018 * unit, color: UIColor.black.withAlphaComponent(0.28).cgColor)
                context.setFillColor(palette.knobDish.cgColor)
                context.fillEllipse(in: collarRect)
                context.restoreGState()
                context.setStrokeColor(UIColor.black.withAlphaComponent(0.25).cgColor)
                context.setLineWidth(0.012 * unit)
                context.strokeEllipse(in: collarRect)

            case .disc, .black:
                drawPlasticTile(in: context, rect: tile, path: tilePath)
            }
        }
    }

    private func drawPlasticTile(in context: CGContext, rect: CGRect, path: UIBezierPath) {
        context.saveGState()
        context.addPath(path.cgPath)
        context.clip()
        drawLinearGradient(
            in: context,
            colors: [palette.tileFill.lighter(0.035), palette.tileFill, palette.tileFill.darker(0.035)],
            locations: [0, 0.45, 1],
            from: CGPoint(x: rect.midX, y: rect.minY),
            to: CGPoint(x: rect.midX, y: rect.maxY)
        )
        context.restoreGState()

        // Top-left light edge and bottom shadow line make the tile feel inset.
        context.saveGState()
        context.setLineWidth(0.55)
        context.setStrokeColor(palette.tileEdge.withAlphaComponent(0.55).cgColor)
        context.addPath(path.cgPath)
        context.strokePath()
        let lower = UIBezierPath()
        lower.move(to: CGPoint(x: rect.minX + 2.2, y: rect.maxY - 0.35))
        lower.addLine(to: CGPoint(x: rect.maxX - 2.2, y: rect.maxY - 0.35))
        context.setStrokeColor(UIColor.black.withAlphaComponent(0.28).cgColor)
        context.setLineWidth(0.65)
        context.addPath(lower.cgPath)
        context.strokePath()
        context.restoreGState()
    }

    private func drawSpeakerGrille(in context: CGContext, tile: CGRect) {
        let unit = KeyboardLayout.unit
        let step = 0.124 * unit
        let holeRadius = 0.0335 * unit
        let center = CGPoint(x: tile.midX, y: tile.midY)
        context.saveGState()
        context.setFillColor(palette.well.withAlphaComponent(0.96).cgColor)
        for ky in -3..<3 {
            for kx in -11..<11 {
                let nx = abs(Double(kx) + 0.5)
                let ny = abs(Double(ky) + 0.5)
                guard nx + ny * 1.5 < 13.3 else { continue }
                let cx = center.x + CGFloat(Double(kx) + 0.5) * step
                let cy = center.y + CGFloat(Double(ky) + 0.5) * step
                context.fillEllipse(in: CGRect(
                    x: cx - holeRadius, y: cy - holeRadius,
                    width: holeRadius * 2, height: holeRadius * 2
                ))
            }
        }
        context.restoreGState()
    }

    private func drawLinearGradient(
        in context: CGContext,
        colors: [UIColor], locations: [CGFloat],
        from start: CGPoint, to end: CGPoint
    ) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors.map { $0.cgColor } as CFArray,
            locations: locations
        ) else { return }
        context.drawLinearGradient(gradient, start: start, end: end, options: [])
    }
}

// MARK: - Tray icon button

enum TrayIconKind {
    case globe
    case sound
}

final class TrayIconButton: UIButton {
    let kind: TrayIconKind
    var palette: BoardPalette = .day { didSet { setNeedsDisplay() } }
    var isIconOn: Bool = true { didSet { setNeedsDisplay() } }

    init(kind: TrayIconKind, palette: BoardPalette) {
        self.kind = kind
        self.palette = palette
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        setTitle(nil, for: .normal)
        accessibilityLabel = kind == .globe ? "Next keyboard" : "Sound"
        if kind == .sound { accessibilityValue = "On" }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.55 : 1.0
            transform = isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), rect.width > 0 else { return }
        let iconSize = rect.height * (26.0 / 44.0)
        let scale = iconSize / 28.0
        context.saveGState()
        context.translateBy(x: rect.midX - iconSize / 2, y: rect.midY - iconSize / 2)
        context.scaleBy(x: scale, y: scale)
        context.setLineWidth(1.55)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(palette.iconInk.cgColor)
        context.setFillColor(UIColor.clear.cgColor)

        switch kind {
        case .globe:
            let circle = UIBezierPath(arcCenter: CGPoint(x: 14, y: 14), radius: 10.6, startAngle: 0, endAngle: .pi * 2, clockwise: true)
            let ellipse = UIBezierPath(ovalIn: CGRect(x: 14 - 4.9, y: 14 - 10.6, width: 9.8, height: 21.2))
            context.addPath(circle.cgPath)
            context.addPath(ellipse.cgPath)
            context.strokePath()

            context.move(to: CGPoint(x: 3.4, y: 14)); context.addLine(to: CGPoint(x: 24.6, y: 14))
            context.move(to: CGPoint(x: 14, y: 3.4)); context.addLine(to: CGPoint(x: 14, y: 24.6))
            context.strokePath()

            let upper = UIBezierPath()
            upper.move(to: CGPoint(x: 5.2, y: 8.4))
            upper.addQuadCurve(to: CGPoint(x: 22.8, y: 8.4), controlPoint: CGPoint(x: 14, y: 12.1))
            context.addPath(upper.cgPath)
            context.strokePath()

            let lower = UIBezierPath()
            lower.move(to: CGPoint(x: 5.2, y: 19.6))
            lower.addQuadCurve(to: CGPoint(x: 22.8, y: 19.6), controlPoint: CGPoint(x: 14, y: 15.9))
            context.addPath(lower.cgPath)
            context.strokePath()

        case .sound:
            let body = UIBezierPath()
            body.move(to: CGPoint(x: 4, y: 11.2))
            body.addLine(to: CGPoint(x: 4, y: 16.8))
            body.addLine(to: CGPoint(x: 7.7, y: 16.8))
            body.addLine(to: CGPoint(x: 13, y: 21.5))
            body.addLine(to: CGPoint(x: 13, y: 6.5))
            body.addLine(to: CGPoint(x: 7.7, y: 11.2))
            body.close()
            context.addPath(body.cgPath)
            context.strokePath()

            if isIconOn {
                let innerWave = UIBezierPath()
                innerWave.move(to: CGPoint(x: 16.8, y: 10.4))
                innerWave.addCurve(
                    to: CGPoint(x: 16.8, y: 17.6),
                    controlPoint1: CGPoint(x: 18.7, y: 12.5),
                    controlPoint2: CGPoint(x: 18.7, y: 15.5)
                )
                let outerWave = UIBezierPath()
                outerWave.move(to: CGPoint(x: 19.8, y: 7.6))
                outerWave.addCurve(
                    to: CGPoint(x: 19.8, y: 20.4),
                    controlPoint1: CGPoint(x: 23.3, y: 11.3),
                    controlPoint2: CGPoint(x: 23.3, y: 16.7)
                )
                context.addPath(innerWave.cgPath)
                context.addPath(outerWave.cgPath)
                context.strokePath()
            } else {
                let cross = UIBezierPath()
                cross.move(to: CGPoint(x: 17.2, y: 11.2))
                cross.addLine(to: CGPoint(x: 22.8, y: 16.8))
                cross.move(to: CGPoint(x: 22.8, y: 11.2))
                cross.addLine(to: CGPoint(x: 17.2, y: 16.8))
                context.addPath(cross.cgPath)
                context.strokePath()
            }
        }
        context.restoreGState()
    }
}
