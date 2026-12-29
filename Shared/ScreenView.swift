import UIKit

/// The little black glass screen: staff lines, birds for typed notes, space
/// stems, transport indicators and the knob HUD. All geometry uses the web
/// page's 330 x 120.6 canvas, scaled into the screen tile.
final class ScreenView: UIView {
    var palette: BoardPalette = .day { didSet { setNeedsDisplay() } }
    var voice: Int = 0 { didSet { setNeedsDisplay() } }
    var isRecording = false { didSet { setNeedsDisplay() } }
    var isPlaying = false { didSet { setNeedsDisplay() } }
    var isBeatOn = false { didSet { setNeedsDisplay() } }

    private var sequence: [SynthTypedChar] = []
    private var playbackHead: Double?
    private var singTimes: [Int: CFTimeInterval] = [:]
    private var hud: (index: Int, value: Float, at: CFTimeInterval)?
    private var toast: (text: String, at: CFTimeInterval)?
    private var displayLink: CADisplayLink?

    private let canvasWidth: CGFloat = 330
    private let canvasHeight: CGFloat = 120.6
    private let staffTop: CGFloat = 47
    private let staffGap: CGFloat = 14
    private let slotStep: CGFloat = 34
    private let initialBirds: [(id: Int, slot: Double, wire: Int, kind: Int, flip: Bool)] = [
        (-10, -2.35, 1, 0, false),
        (-11, -3.5, 1, 2, true),
        (-12, -5.15, 3, 1, false),
        (-13, -1.1, 3, 3, true)
    ]
    private let specks: [(x: CGFloat, y: CGFloat, r: CGFloat)] = (0..<36).map { i in
        let h = sin(Double(i) * 91.7 + 3.1) * 43758.5
        let seed = h - floor(h)
        return (
            CGFloat((Double(i) * 137.5).truncatingRemainder(dividingBy: 330)),
            CGFloat(8 + (Double(i) * 61.8).truncatingRemainder(dividingBy: 104)),
            CGFloat(0.45 + Double((i * 7) % 5) * 0.12) * (seed > 0.4 ? 1 : 0.7)
        )
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
        layer.cornerRadius = 2.2
        layer.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        displayLink?.invalidate()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startAnimating()
        } else {
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    private func startAnimating() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFramesPerSecond = 30
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step() {
        setNeedsDisplay()
    }

    // MARK: - Inputs

    func setSequence(_ chars: [SynthTypedChar], cursorSlot: Double? = nil) {
        sequence = chars
        if let cursorSlot {
            playbackHead = cursorSlot
        } else if !isPlaying {
            playbackHead = nil
        }
        let ids = Set(chars.map(\.id))
        singTimes = singTimes.filter { $0.key < 0 || ids.contains($0.key) }
        setNeedsDisplay()
    }

    func setTransport(recording: Bool, playing: Bool, beat: Bool) {
        isRecording = recording
        isPlaying = playing
        isBeatOn = beat
        if !playing { playbackHead = nil }
        setNeedsDisplay()
    }

    func highlight(id: Int, slot: Int) {
        singTimes[id] = CACurrentMediaTime()
        playbackHead = Double(slot)
        setNeedsDisplay()
    }

    func singInitialBird(index: Int) {
        singTimes[-10 - index] = CACurrentMediaTime()
        setNeedsDisplay()
    }

    func showKnobHUD(index: Int, value: Float) {
        hud = (index, value, CACurrentMediaTime())
        startAnimating()
        setNeedsDisplay()
    }

    func showSavedToast(_ name: String) {
        toast = (name, CACurrentMediaTime())
        setNeedsDisplay()
    }

    // MARK: - Drawing

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), bounds.width > 0, bounds.height > 0 else { return }
        context.saveGState()
        context.scaleBy(x: bounds.width / canvasWidth, y: bounds.height / canvasHeight)

        palette.screenBackground.setFill()
        context.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
        drawSpecks(in: context)

        let now = CACurrentMediaTime()
        var baseAlpha: CGFloat = 1
        var hudAlpha: CGFloat = 0
        if let hud {
            let elapsed = now - hud.at
            if elapsed > 1.35 {
                self.hud = nil
            } else {
                let strength = max(0, min(1, (1.35 - elapsed) / 0.22))
                baseAlpha = 1 - CGFloat(strength) * 0.86
                hudAlpha = CGFloat(strength)
            }
        }

        context.saveGState()
        context.setAlpha(baseAlpha)
        drawStaff(in: context, now: now)
        drawSpaceStems(in: context, now: now)
        drawBirds(in: context, now: now)
        drawHeader(in: context, now: now)
        drawToast(in: context, now: now)
        context.restoreGState()

        if let hud, hudAlpha > 0.001 {
            context.saveGState()
            context.setAlpha(hudAlpha)
            drawKnobHUD(in: context, index: hud.index, value: hud.value)
            context.restoreGState()
        }
        context.restoreGState()
    }

    private func drawSpecks(in context: CGContext) {
        context.setFillColor(palette.screenInk.withAlphaComponent(0.34).cgColor)
        for speck in specks {
            context.fillEllipse(in: CGRect(
                x: speck.x, y: speck.y, width: speck.r, height: speck.r
            ))
        }
    }

    private func wave(at x: CGFloat, line: Int, now: CFTimeInterval) -> CGFloat {
        let t = CGFloat(now)
        return sin((x + t * 14) * 0.045 + CGFloat(line) * 1.7) * 0.85
            + sin(x * 0.11 + t * 1.25 + CGFloat(line) * 0.8) * 0.4
    }

    private func drawStaff(in context: CGContext, now: CFTimeInterval) {
        context.setStrokeColor(palette.screenInk.withAlphaComponent(0.48).cgColor)
        context.setLineWidth(1.05)
        context.setLineCap(.round)
        for line in 0..<5 {
            let baseY = staffTop + CGFloat(line) * staffGap
            let path = CGMutablePath()
            var first = true
            var x: CGFloat = -4
            while x <= canvasWidth + 4 {
                let point = CGPoint(x: x, y: baseY + wave(at: x, line: line, now: now))
                if first { path.move(to: point); first = false } else { path.addLine(to: point) }
                x += 5
            }
            context.addPath(path)
            context.strokePath()
        }

        if isPlaying {
            context.setStrokeColor(palette.screenRed.cgColor)
            context.setLineWidth(1.5)
            let x = canvasWidth * 0.44
            context.move(to: CGPoint(x: x, y: 0)); context.addLine(to: CGPoint(x: x, y: 7))
            context.move(to: CGPoint(x: x, y: canvasHeight - 7)); context.addLine(to: CGPoint(x: x, y: canvasHeight))
            context.strokePath()
        }
    }

    private func headOffset() -> CGFloat {
        let cursor: Double
        if let playbackHead {
            cursor = playbackHead
        } else if sequence.isEmpty {
            cursor = -2.5
        } else {
            cursor = Double(sequence.count) - 0.5
        }
        let factor: CGFloat
        if playbackHead != nil {
            factor = 0.44
        } else if sequence.isEmpty {
            factor = 0.52
        } else {
            factor = 0.74
        }
        return CGFloat(cursor) * slotStep - canvasWidth * factor
    }

    private func drawSpaceStems(in context: CGContext, now: CFTimeInterval) {
        let head = headOffset()
        for (slot, char) in sequence.enumerated() where char.isSpaceOrNewline {
            let x = CGFloat(slot) * slotStep - head
            guard x > -12, x < canvasWidth + 12 else { continue }
            context.setStrokeColor(UIColor(hex: 0x8B7D70).withAlphaComponent(0.88).cgColor)
            context.setLineWidth(2.2)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: x, y: canvasHeight + 4))
            context.addLine(to: CGPoint(x: x, y: 33))
            context.strokePath()

            context.setLineWidth(1.7)
            for line in 0..<5 {
                let y = staffTop + CGFloat(line) * staffGap + 2.4
                context.move(to: CGPoint(x: x - 5.8, y: y))
                context.addLine(to: CGPoint(x: x + 5.8, y: y))
            }
            context.strokePath()
        }
    }

    private func drawBirds(in context: CGContext, now: CFTimeInterval) {
        let head = headOffset()

        // Four birds are always on the staff before anything is typed.
        for bird in initialBirds {
            let x = CGFloat(bird.slot) * slotStep - head
            guard x > -45, x < canvasWidth + 45 else { continue }
            let wireY = staffTop + CGFloat(bird.wire) * staffGap + wave(at: x, line: bird.wire, now: now)
            let elapsed = singTimes[bird.id].map { now - $0 } ?? 9
            let singing = elapsed >= 0 && elapsed < 0.45 ? max(0, 1 - elapsed / 0.24) : 0
            let wing = sin(CGFloat(now) * 2.2 + CGFloat(bird.id) * 0.9) * 0.18
            drawBird(
                in: context, kind: bird.kind,
                at: CGPoint(x: x, y: wireY - 13 - CGFloat(singing) * 5),
                scale: 1 + CGFloat(singing) * 0.18, flip: bird.flip, wing: wing,
                singing: CGFloat(singing), now: now, elapsed: elapsed
            )
        }

        for (slot, char) in sequence.enumerated() where !char.isSpaceOrNewline {
            let x = CGFloat(slot) * slotStep - head
            guard x > -60, x < canvasWidth + 60 else { continue }
            let wire: Int
            if let noteIndex = char.noteIndex {
                wire = max(0, min(4, 4 - Int(floor(Double(noteIndex) / 16.0 * 5.0))))
            } else {
                wire = 4
            }
            let wireY = staffTop + CGFloat(wire) * staffGap + wave(at: x, line: wire, now: now)
            let elapsed = singTimes[char.id].map { now - $0 } ?? 9
            let singing = elapsed >= 0 && elapsed < 0.45 ? max(0, 1 - elapsed / 0.24) : 0
            let seedValue = sin(Double(char.id) * 91.7 + 3.1) * 43758.5
            let seed = seedValue - floor(seedValue)
            let isPercussion = char.isPercussion
            let flap = seed > 0.55 ? -0.35 : 0.35
            let wing = sin(CGFloat(now) * 2.4 + CGFloat(seed) * 6.0) * 0.2 + (singing > 0 ? 0.35 : 0)

            if isPercussion {
                drawPercussionMark(
                    in: context, at: CGPoint(x: x, y: wireY - 9 - CGFloat(singing) * 4),
                    kind: char.drumKind ?? 3, scale: 1 + CGFloat(singing) * 0.22,
                    singing: CGFloat(singing), now: now, elapsed: elapsed, color: palette.screenInk
                )
            } else {
                drawBird(
                    in: context, kind: char.voice,
                    at: CGPoint(x: x, y: wireY - 13 - CGFloat(singing) * 5),
                    scale: 1 + CGFloat(singing) * 0.2, flip: seed < 0.28 && char.voice != 3,
                    wing: wing, singing: CGFloat(singing), now: now, elapsed: elapsed
                )
            }
            _ = flap
        }
    }

    private func drawBird(
        in context: CGContext, kind: Int, at point: CGPoint, scale: CGFloat,
        flip: Bool, wing: CGFloat, singing: CGFloat, now: CFTimeInterval, elapsed: CFTimeInterval
    ) {
        let lineWidth: CGFloat = 1.7
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.scaleBy(x: flip ? -scale : scale, y: scale)
        context.setLineWidth(lineWidth / scale)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let ink = palette.screenInk
        let dark = palette.screenBackground
        let body = UIBezierPath()

        switch kind {
        case 1: // standing bird
            body.move(to: CGPoint(x: -17, y: -6.5))
            body.addLine(to: CGPoint(x: -6, y: -13))
            body.addCurve(to: CGPoint(x: 5, y: -21.5), controlPoint1: CGPoint(x: -2, y: -18.5), controlPoint2: CGPoint(x: 3.5, y: -17.5))
            body.addCurve(to: CGPoint(x: 12.3, y: -20.2), controlPoint1: CGPoint(x: 6.2, y: -25.4), controlPoint2: CGPoint(x: 12.6, y: -25))
            body.addCurve(to: CGPoint(x: 8.5, y: -7), controlPoint1: CGPoint(x: 12, y: -16), controlPoint2: CGPoint(x: 13, y: -12))
            body.addCurve(to: CGPoint(x: -7, y: -5.8), controlPoint1: CGPoint(x: 4.5, y: -2.8), controlPoint2: CGPoint(x: -3, y: -3.2))
            body.addLine(to: CGPoint(x: -16, y: -3.5))
            body.close()

        case 2: // leaning bird
            body.move(to: CGPoint(x: -17, y: 5.5))
            body.addLine(to: CGPoint(x: -7, y: -7))
            body.addCurve(to: CGPoint(x: 6.5, y: -22.8), controlPoint1: CGPoint(x: -5, y: -15), controlPoint2: CGPoint(x: 1, y: -22.6))
            body.addCurve(to: CGPoint(x: 11.2, y: -15), controlPoint1: CGPoint(x: 11.5, y: -22.8), controlPoint2: CGPoint(x: 12.6, y: -18.5))
            body.addCurve(to: CGPoint(x: -1.5, y: -4.5), controlPoint1: CGPoint(x: 9, y: -8.5), controlPoint2: CGPoint(x: 4, y: -4.2))
            body.addLine(to: CGPoint(x: -11, y: 6.5))
            body.addLine(to: CGPoint(x: -10.5, y: 0.5))
            body.close()

        case 3: // owl
            body.move(to: CGPoint(x: -8, y: -26))
            body.addLine(to: CGPoint(x: -3.8, y: -23.8))
            body.addQuadCurve(to: CGPoint(x: 3.8, y: -23.8), controlPoint: CGPoint(x: 0, y: -24.8))
            body.addLine(to: CGPoint(x: 8, y: -26))
            body.addCurve(to: CGPoint(x: 0, y: -3.2), controlPoint1: CGPoint(x: 9.6, y: -18), controlPoint2: CGPoint(x: 9.6, y: -3.2))
            body.addCurve(to: CGPoint(x: -8, y: -26), controlPoint1: CGPoint(x: -9.6, y: -3.2), controlPoint2: CGPoint(x: -9.6, y: -18))
            body.close()

        default: // round keys bird
            body.move(to: CGPoint(x: -15, y: -12.5))
            body.addLine(to: CGPoint(x: -7.5, y: -11))
            body.addCurve(to: CGPoint(x: 5.6, y: -22.6), controlPoint1: CGPoint(x: -6, y: -19), controlPoint2: CGPoint(x: 0, y: -23.5))
            body.addCurve(to: CGPoint(x: 11.1, y: -13), controlPoint1: CGPoint(x: 10.5, y: -21.8), controlPoint2: CGPoint(x: 12.3, y: -17.5))
            body.addCurve(to: CGPoint(x: -0.5, y: -3.8), controlPoint1: CGPoint(x: 9.4, y: -6.5), controlPoint2: CGPoint(x: 4.5, y: -3.6))
            body.addCurve(to: CGPoint(x: -10.5, y: -8.6), controlPoint1: CGPoint(x: -5, y: -4), controlPoint2: CGPoint(x: -8, y: -6.5))
            body.close()
        }

        if singing > 0.05 {
            ink.setFill()
            body.fill()
            dark.setStroke()
            context.setLineWidth(2.0 / scale)
            body.lineWidth = 2.0 / scale
            body.stroke()
        } else {
            dark.withAlphaComponent(0.6).setFill()
            body.fill()
            ink.setStroke()
            body.lineWidth = lineWidth / scale
            body.stroke()
        }

        let lineColor: UIColor = singing > 0.05 ? dark : ink
        lineColor.setStroke()

        // Beak.
        let beak = UIBezierPath()
        switch kind {
        case 3:
            beak.move(to: CGPoint(x: -1.6, y: -14.5))
            beak.addLine(to: CGPoint(x: 0, y: -11.8))
            beak.addLine(to: CGPoint(x: 1.6, y: -14.5))
        case 1:
            beak.move(to: CGPoint(x: 12.5, y: -19.5))
            beak.addLine(to: CGPoint(x: 17.5, y: -17))
            beak.addLine(to: CGPoint(x: 12.2, y: -15.4))
            beak.close()
        case 2:
            beak.move(to: CGPoint(x: 10.8, y: -15.2))
            beak.addLine(to: CGPoint(x: 15.6, y: -13.2))
            beak.addLine(to: CGPoint(x: 10.4, y: -11.6))
            beak.close()
        default:
            beak.move(to: CGPoint(x: 10.4, y: -15.4))
            beak.addLine(to: CGPoint(x: 15.4, y: -13.1))
            beak.addLine(to: CGPoint(x: 10.0, y: -11.8))
            beak.close()
        }
        lineColor.setStroke()
        beak.lineWidth = lineWidth / scale
        beak.stroke()

        // Eye or eyes.
        if kind == 3 {
            let eyeStroke = UIBezierPath()
            eyeStroke.addArc(withCenter: CGPoint(x: -3.4, y: -18.5), radius: 3.3, startAngle: 0, endAngle: .pi * 2, clockwise: true)
            eyeStroke.addArc(withCenter: CGPoint(x: 3.4, y: -18.5), radius: 3.3, startAngle: 0, endAngle: .pi * 2, clockwise: true)
            eyeStroke.lineWidth = lineWidth / scale
            lineColor.setStroke()
            eyeStroke.stroke()
            (singing > 0.05 ? dark : ink).setFill()
            context.fillEllipse(in: CGRect(x: -4.2, y: -19.3, width: 2.0, height: 2.0))
            context.fillEllipse(in: CGRect(x: 2.6, y: -19.3, width: 2.0, height: 2.0))
        } else {
            let eyeCenter = kind == 1 ? CGPoint(x: 9, y: -21.3) : kind == 2 ? CGPoint(x: 7.8, y: -18.7) : CGPoint(x: 6.9, y: -17.4)
            (singing > 0.05 ? dark : ink).setFill()
            context.fillEllipse(in: CGRect(x: eyeCenter.x - 1.35, y: eyeCenter.y - 1.35, width: 2.7, height: 2.7))
        }

        // Wing flutter.
        let wingPath = UIBezierPath()
        let wingBaseY: CGFloat = kind == 3 ? -11.5 : -13.5
        let lift = CGFloat(wing) * 10
        wingPath.move(to: CGPoint(x: 1, y: wingBaseY))
        wingPath.addQuadCurve(to: CGPoint(x: -10, y: wingBaseY - 1.5), controlPoint: CGPoint(x: -5, y: wingBaseY - 5 - lift))
        wingPath.addQuadCurve(to: CGPoint(x: 0, y: wingBaseY + 2.8), controlPoint: CGPoint(x: -6, y: wingBaseY + 2.2))
        wingPath.lineWidth = lineWidth / scale
        lineColor.setStroke()
        wingPath.stroke()

        // Tiny legs for the standing and round birds.
        if kind == 0 || kind == 1 {
            context.setStrokeColor(lineColor.cgColor)
            context.setLineWidth(lineWidth / scale)
            let legX: CGFloat = kind == 0 ? -0.4 : -1.0
            let legTop: CGFloat = kind == 0 ? -4 : -4
            context.move(to: CGPoint(x: legX, y: legTop)); context.addLine(to: CGPoint(x: legX - 0.6, y: 1.5))
            context.move(to: CGPoint(x: legX + 4, y: legTop)); context.addLine(to: CGPoint(x: legX + 3.4, y: 1.5))
            context.strokePath()
        }
        context.restoreGState()

        // Singing halo: little blue arcs like the web page.
        if singing > 0.05, elapsed < 0.5 {
            let side: CGFloat = flip ? -1 : 1
            let center = CGPoint(x: point.x + 13 * side * scale, y: point.y - 17 * scale)
            context.saveGState()
            context.setStrokeColor(palette.screenBlue.withAlphaComponent(0.85).cgColor)
            context.setLineWidth(1.5)
            context.setLineCap(.round)
            for ring in 0..<3 {
                let radius = (5 + CGFloat(elapsed) * 20 + CGFloat(ring) * 4.2) * scale
                let start = side > 0 ? -0.9 : .pi - 0.6
                let end = side > 0 ? -0.05 : .pi + 0.5
                context.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
                context.strokePath()
            }
            context.restoreGState()
        }
    }

    private func drawPercussionMark(
        in context: CGContext, at point: CGPoint, kind: Int, scale: CGFloat,
        singing: CGFloat, now: CFTimeInterval, elapsed: CFTimeInterval, color: UIColor
    ) {
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.scaleBy(x: scale, y: scale)
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(1.7)
        context.setLineCap(.round)

        switch kind {
        case 0, 3: // kick / rim: a little circle
            context.strokeEllipse(in: CGRect(x: -5, y: -5, width: 10, height: 10))
            if kind == 0 { context.fillEllipse(in: CGRect(x: -2, y: -2, width: 4, height: 4)) }
        case 1, 4: // snare / clap: zigzag
            let path = UIBezierPath()
            path.move(to: CGPoint(x: -8, y: 3)); path.addLine(to: CGPoint(x: -3, y: -4))
            path.addLine(to: CGPoint(x: 1, y: 3)); path.addLine(to: CGPoint(x: 5, y: -4)); path.addLine(to: CGPoint(x: 9, y: 3))
            path.lineWidth = 1.7
            color.setStroke()
            path.stroke()
        default: // hats: a small sparkle
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: -8)); path.addLine(to: CGPoint(x: 0, y: 8))
            path.move(to: CGPoint(x: -8, y: 0)); path.addLine(to: CGPoint(x: 8, y: 0))
            path.lineWidth = 1.7
            color.setStroke()
            path.stroke()
        }
        context.restoreGState()
    }

    private func drawHeader(in context: CGContext, now: CFTimeInterval) {
        let ink = palette.screenInk

        // Voice marker and label.
        if voice == 0 {
            context.setStrokeColor(ink.cgColor)
            context.setLineWidth(1.7)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: 13, y: 7.5))
            context.addLine(to: CGPoint(x: 13, y: 20))
            context.strokePath()
        } else {
            drawText(
                "\(voice + 1)", origin: CGPoint(x: 10, y: 7.2), size: 12.5,
                weight: .regular, color: ink, kern: 1.0
            )
        }
        drawText(
            KeyboardLayout.voiceNames[max(0, min(3, voice))],
            origin: CGPoint(x: 26, y: 7.5), size: 6.4, weight: .semibold,
            color: ink.withAlphaComponent(0.82), kern: 0.9
        )

        if isRecording {
            if now.truncatingRemainder(dividingBy: 1.0) < 0.6 {
                context.setFillColor(palette.screenRed.cgColor)
                context.fillEllipse(in: CGRect(x: canvasWidth - 18, y: 8.6, width: 7.6, height: 7.6))
            }
            drawText(
                "REC", origin: CGPoint(x: canvasWidth - 24, y: 9.2), size: 6.2,
                weight: .semibold, color: palette.screenRed, kern: 0.6,
                rightEdge: canvasWidth - 24
            )
        } else if isPlaying {
            let triangle = UIBezierPath()
            triangle.move(to: CGPoint(x: canvasWidth - 19, y: 8))
            triangle.addLine(to: CGPoint(x: canvasWidth - 10.5, y: 12.4))
            triangle.addLine(to: CGPoint(x: canvasWidth - 19, y: 16.8))
            triangle.close()
            ink.setFill()
            triangle.fill()
        }
    }

    private func drawToast(in context: CGContext, now: CFTimeInterval) {
        guard let toast else { return }
        let elapsed = now - toast.at
        if elapsed > 1.8 {
            self.toast = nil
            return
        }
        let alpha: CGFloat = elapsed < 1.2 ? 1 : CGFloat(max(0, (1.8 - elapsed) / 0.6))
        context.saveGState()
        context.setAlpha(alpha)
        drawText(
            "SAVED", origin: CGPoint(x: canvasWidth - 18, y: 9.2), size: 6.2,
            weight: .semibold, color: palette.screenOchre, kern: 0.6,
            rightEdge: canvasWidth - 18
        )
        context.restoreGState()
    }

    private func drawKnobHUD(in context: CGContext, index: Int, value: Float) {
        let safeIndex = max(0, min(3, index))
        let color = palette.screenHUDColors[safeIndex]
        let name = KeyboardLayout.knobNames[safeIndex]
        let shownValue: Int
        if safeIndex == 3 {
            shownValue = max(60, min(140, Int((60 + value * 80).rounded())))
        } else {
            shownValue = Int((value * 99).rounded())
        }

        drawText(name, origin: CGPoint(x: 20, y: 31), size: 12, weight: .bold, color: color, kern: 1.7)
        let numberFont = UIFont.systemFont(ofSize: 56, weight: .bold)
        let numberKern: CGFloat = 3.2
        drawText(
            "\(shownValue)", origin: CGPoint(x: canvasWidth - 20, y: 31), size: 56,
            weight: .bold, color: color, kern: numberKern, rightEdge: canvasWidth - 20
        )

        let referenceWidth = ("140" as NSString).size(withAttributes: [.font: numberFont, .kern: numberKern]).width
        let spacing = (canvasWidth - 62 - referenceWidth) / 21.0
        context.setLineWidth(1.9)
        context.setLineCap(.round)
        for i in 0..<21 {
            let x = 21 + CGFloat(i) * spacing
            let active = Float(i) / 20.0 <= value + 0.001
            context.setStrokeColor(color.withAlphaComponent(active ? 1 : 0.28).cgColor)
            context.move(to: CGPoint(x: x, y: 87))
            context.addLine(to: CGPoint(x: x, y: active ? 67 : 78))
            context.strokePath()
        }
    }

    private func drawText(
        _ text: String, origin: CGPoint, size: CGFloat, weight: UIFont.Weight,
        color: UIColor, kern: CGFloat = 0, rightEdge: CGFloat? = nil
    ) {
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: color, .kern: kern
        ]
        let string = text as NSString
        var point = origin
        if let rightEdge {
            let width = string.size(withAttributes: attributes).width
            point.x = rightEdge - width
        }
        string.draw(at: point, withAttributes: attributes)
    }
}
