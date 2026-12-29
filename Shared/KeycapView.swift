import UIKit

/// The raised plastic cap of one key. The board handles touches; this view
/// only draws the cap and animates its press.
final class KeycapView: UIView {
    let key: BoardKey

    private let capLayer = CALayer()
    private let fillLayer = CALayer()
    private let gradientLayer = CAGradientLayer()
    private let overlayLayer = CAGradientLayer()
    private let innerLayer = CALayer()
    private let innerGradient = CAGradientLayer()
    private let label = UILabel()
    private let iconFillLayer = CAShapeLayer()
    private let iconStrokeLayer = CAShapeLayer()

    private var palette: BoardPalette
    private var layerIndex = 0
    private var shiftState: ShiftState = .off
    private var activeVoice = 0
    private var isRecording = false
    private var isPlaying = false
    private var isBeatOn = false
    private var isPressed = false
    private var isConfigured = false

    init(key: BoardKey, palette: BoardPalette) {
        self.key = key
        self.palette = palette
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false

        layer.masksToBounds = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1.5)

        fillLayer.masksToBounds = true
        fillLayer.borderWidth = 0.6
        fillLayer.borderColor = palette.capEdge.withAlphaComponent(0.75).cgColor

        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 1)

        overlayLayer.startPoint = CGPoint(x: 0.5, y: 0)
        overlayLayer.endPoint = CGPoint(x: 0.5, y: 1)
        overlayLayer.colors = [
            UIColor.white.withAlphaComponent(0.36).cgColor,
            UIColor.white.withAlphaComponent(0.0).cgColor,
            UIColor.black.withAlphaComponent(0.07).cgColor
        ]
        overlayLayer.locations = [0, 0.46, 1]

        innerLayer.masksToBounds = true
        innerLayer.borderWidth = 0.7
        innerLayer.borderColor = UIColor.black.withAlphaComponent(0.65).cgColor
        innerGradient.startPoint = CGPoint(x: 0.5, y: 0)
        innerGradient.endPoint = CGPoint(x: 0.5, y: 1)

        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = false
        label.isUserInteractionEnabled = false

        iconFillLayer.fillColor = palette.iconInk.cgColor
        iconStrokeLayer.fillColor = UIColor.clear.cgColor
        iconStrokeLayer.lineCap = .round
        iconStrokeLayer.lineJoin = .round

        layer.addSublayer(capLayer)
        addSubview(label)
        capLayer.addSublayer(fillLayer)
        fillLayer.addSublayer(gradientLayer)
        fillLayer.addSublayer(overlayLayer)
        fillLayer.addSublayer(innerLayer)
        innerLayer.addSublayer(innerGradient)
        capLayer.addSublayer(iconFillLayer)
        capLayer.addSublayer(iconStrokeLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capLayer.frame = bounds
        let radius = bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        layer.shadowRadius = bounds.height * 0.11
        fillLayer.frame = bounds
        fillLayer.cornerRadius = radius
        gradientLayer.frame = fillLayer.bounds
        overlayLayer.frame = fillLayer.bounds
        let innerInset = bounds.height * 0.05
        innerLayer.frame = fillLayer.bounds.insetBy(dx: innerInset, dy: innerInset)
        innerLayer.cornerRadius = innerLayer.bounds.height / 2
        innerGradient.frame = innerLayer.bounds
        label.frame = bounds
        iconFillLayer.frame = bounds
        iconStrokeLayer.frame = bounds
        CATransaction.commit()
        applyContent()
    }

    func update(
        palette: BoardPalette,
        layerIndex: Int,
        shiftState: ShiftState,
        activeVoice: Int,
        isRecording: Bool,
        isPlaying: Bool,
        isBeatOn: Bool
    ) {
        self.palette = palette
        self.layerIndex = layerIndex
        self.shiftState = shiftState
        self.activeVoice = activeVoice
        self.isRecording = isRecording
        self.isPlaying = isPlaying
        self.isBeatOn = isBeatOn
        isConfigured = true
        applyContent()
    }

    private func capForDisplay() -> KeyCap {
        let index = min(max(layerIndex, 0), key.caps.count - 1)
        var cap = key.caps[index]
        // Labels come from `mark`, but letter, number, and symbol caps store
        // their text in `character`. Move that text to `mark` on every layer,
        // otherwise the 123 layer draws blank caps.
        if cap.mark == nil, let character = cap.character {
            if layerIndex == 0, shiftState.isActive, let shifted = cap.shifted {
                cap.mark = shifted
            } else {
                cap.mark = character
            }
            cap.markSize = .regular
            cap.character = nil
            cap.shifted = nil
            cap.icon = nil
        }
        return cap
    }

    private func applyContent() {
        guard isConfigured, bounds.width > 0 else { return }

        let cap = capForDisplay()
        let isBlack = key.kind == .black
        let isShiftKey = key.action == .shift

        var tintAmount: CGFloat = 0
        if isShiftKey && shiftState.isActive {
            tintAmount = shiftState == .locked ? 0.26 : 0.12
        }
        if isActiveControlKey {
            tintAmount = max(tintAmount, 0.16)
        }

        let topColor = (isBlack ? palette.blackTop : palette.capTop).mixed(with: palette.hot, amount: tintAmount)
        let bottomColor = (isBlack ? palette.blackBottom : palette.capBottom).mixed(with: palette.hot, amount: tintAmount)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = [topColor.cgColor, bottomColor.cgColor]
        fillLayer.borderColor = palette.capEdge.withAlphaComponent(0.75).cgColor

        innerLayer.isHidden = !isBlack
        innerGradient.colors = [palette.blackTop.cgColor, palette.blackBottom.cgColor]

        let unit = bounds.height / 0.66
        setupIcons(for: cap, unit: unit, isBlack: isBlack)

        if let mark = cap.mark, cap.icon == nil {
            label.isHidden = false
            label.text = mark
            let fontSize: CGFloat
            switch cap.markSize {
            case .regular: fontSize = bounds.height * 0.585
            case .small: fontSize = bounds.height * 0.405
            case .label: fontSize = bounds.height * 0.455
            }
            label.font = KeycapView.roundedFont(size: fontSize, weight: .light)
            var textColor = isBlack ? palette.blackText : palette.capText
            if isShiftKey && shiftState.isActive {
                textColor = palette.hot.mixed(with: palette.capText, amount: 0.08)
            }
            if isActiveControlKey && !isShiftKey {
                textColor = palette.hot.mixed(with: isBlack ? palette.blackText : palette.capText, amount: 0.06)
            }
            label.textColor = textColor
            label.frame = bounds
        } else {
            label.isHidden = true
            label.text = nil
        }
        CATransaction.commit()
    }

    private var isActiveControlKey: Bool {
        switch key.action {
        case .record: return isRecording
        case .play: return isPlaying
        case .beat: return isBeatOn
        case .voice(let index): return index == activeVoice
        default: return false
        }
    }

    private func setupIcons(for cap: KeyCap, unit: CGFloat, isBlack: Bool) {
        guard let icon = cap.icon else {
            iconFillLayer.isHidden = true
            iconStrokeLayer.isHidden = true
            iconFillLayer.path = nil
            iconStrokeLayer.path = nil
            return
        }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let fillPath = UIBezierPath()
        let strokePath = UIBezierPath()
        var strokeWidth = 0.024 * unit
        let baseInk = isBlack ? palette.blackText : palette.iconInk

        switch icon {
        case .record:
            let radius = 0.092 * unit
            fillPath.addArc(
                withCenter: center, radius: radius,
                startAngle: 0, endAngle: .pi * 2, clockwise: true
            )
            iconFillLayer.fillColor = palette.hot.cgColor
            iconStrokeLayer.strokeColor = UIColor.clear.cgColor
            strokeWidth = 0

        case .play:
            fillPath.move(to: CGPoint(x: center.x - 0.068 * unit, y: center.y - 0.088 * unit))
            fillPath.addLine(to: CGPoint(x: center.x + 0.092 * unit, y: center.y))
            fillPath.addLine(to: CGPoint(x: center.x - 0.068 * unit, y: center.y + 0.088 * unit))
            fillPath.close()
            let color = isPlaying ? palette.hot : baseInk
            iconFillLayer.fillColor = color.cgColor
            iconStrokeLayer.strokeColor = color.cgColor
            strokeWidth = 0.02 * unit

        case .stop:
            let side = 0.15 * unit
            fillPath.append(UIBezierPath(
                roundedRect: CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side),
                cornerRadius: 0.012 * unit
            ))
            iconFillLayer.fillColor = baseInk.cgColor
            iconStrokeLayer.strokeColor = baseInk.cgColor
            strokeWidth = 0.018 * unit

        case .delete:
            strokePath.move(to: CGPoint(x: center.x - 0.08 * unit, y: center.y - 0.10 * unit))
            strokePath.addLine(to: CGPoint(x: center.x + 0.17 * unit, y: center.y - 0.10 * unit))
            strokePath.addLine(to: CGPoint(x: center.x + 0.17 * unit, y: center.y + 0.10 * unit))
            strokePath.addLine(to: CGPoint(x: center.x - 0.08 * unit, y: center.y + 0.10 * unit))
            strokePath.addLine(to: CGPoint(x: center.x - 0.18 * unit, y: center.y))
            strokePath.close()
            strokePath.move(to: CGPoint(x: center.x - 0.01 * unit, y: center.y - 0.045 * unit))
            strokePath.addLine(to: CGPoint(x: center.x + 0.08 * unit, y: center.y + 0.045 * unit))
            strokePath.move(to: CGPoint(x: center.x + 0.08 * unit, y: center.y - 0.045 * unit))
            strokePath.addLine(to: CGPoint(x: center.x - 0.01 * unit, y: center.y + 0.045 * unit))
            iconFillLayer.fillColor = UIColor.clear.cgColor
            iconStrokeLayer.strokeColor = baseInk.cgColor

        case .returnArrow:
            strokePath.move(to: CGPoint(x: center.x + 0.16 * unit, y: center.y - 0.10 * unit))
            strokePath.addLine(to: CGPoint(x: center.x + 0.16 * unit, y: center.y + 0.035 * unit))
            strokePath.addLine(to: CGPoint(x: center.x - 0.16 * unit, y: center.y + 0.035 * unit))
            strokePath.move(to: CGPoint(x: center.x - 0.075 * unit, y: center.y - 0.05 * unit))
            strokePath.addLine(to: CGPoint(x: center.x - 0.16 * unit, y: center.y + 0.035 * unit))
            strokePath.addLine(to: CGPoint(x: center.x - 0.075 * unit, y: center.y + 0.12 * unit))
            iconFillLayer.fillColor = UIColor.clear.cgColor
            iconStrokeLayer.strokeColor = baseInk.cgColor

        case .beat:
            strokePath.move(to: CGPoint(x: center.x - 0.048 * unit, y: center.y - 0.125 * unit))
            strokePath.addLine(to: CGPoint(x: center.x + 0.032 * unit, y: center.y - 0.125 * unit))
            strokePath.addLine(to: CGPoint(x: center.x + 0.092 * unit, y: center.y + 0.115 * unit))
            strokePath.addLine(to: CGPoint(x: center.x - 0.108 * unit, y: center.y + 0.115 * unit))
            strokePath.close()
            strokePath.move(to: CGPoint(x: center.x - 0.028 * unit, y: center.y + 0.07 * unit))
            strokePath.addLine(to: CGPoint(x: center.x + 0.098 * unit, y: center.y - 0.082 * unit))
            let color = isBeatOn ? palette.hot : baseInk
            iconStrokeLayer.strokeColor = color.cgColor
            iconFillLayer.fillColor = color.cgColor
            let dot = UIBezierPath(
                arcCenter: CGPoint(x: center.x + 0.105 * unit, y: center.y - 0.09 * unit),
                radius: 0.026 * unit, startAngle: 0, endAngle: .pi * 2, clockwise: true
            )
            fillPath.append(dot)
            strokeWidth = 0.022 * unit

        case .voiceBar:
            strokePath.move(to: CGPoint(x: center.x, y: center.y - 0.115 * unit))
            strokePath.addLine(to: CGPoint(x: center.x, y: center.y + 0.115 * unit))
            let active = isActiveControlKey
            iconFillLayer.fillColor = UIColor.clear.cgColor
            iconStrokeLayer.strokeColor = (active ? palette.hot : baseInk).cgColor
            strokeWidth = 0.022 * unit
        }

        iconFillLayer.path = fillPath.isEmpty ? nil : fillPath.cgPath
        iconFillLayer.isHidden = fillPath.isEmpty
        iconStrokeLayer.path = strokePath.isEmpty ? nil : strokePath.cgPath
        iconStrokeLayer.lineWidth = strokeWidth
        iconStrokeLayer.isHidden = strokePath.isEmpty

        if icon == .record {
            iconFillLayer.fillColor = (isRecording ? palette.hot : palette.hot.mixed(with: palette.capText, amount: 0.08)).cgColor
        }
        if icon == .delete || icon == .returnArrow || icon == .beat || icon == .voiceBar {
            iconFillLayer.fillColor = icon == .beat ? (isBeatOn ? palette.hot.cgColor : baseInk.cgColor) : UIColor.clear.cgColor
        }
    }

    func setPressed(_ pressed: Bool, animated: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        let dy = pressed ? bounds.height * 0.04 : 0
        let target = CATransform3DMakeTranslation(0, dy, 0)
        let currentY = (layer.presentation()?.value(forKeyPath: "transform.translation.y") as? CGFloat) ?? (pressed ? 0 : dy)

        if animated {
            let animation = CASpringAnimation(keyPath: "transform.translation.y")
            animation.fromValue = currentY
            animation.toValue = dy
            animation.mass = 0.7
            animation.stiffness = pressed ? 560 : 300
            animation.damping = pressed ? 30 : 15
            animation.initialVelocity = 0
            animation.duration = animation.settlingDuration
            layer.transform = target
            layer.add(animation, forKey: "press")
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = target
            CATransaction.commit()
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.07 : 0)
        overlayLayer.opacity = pressed ? 0.12 : 0
        overlayLayer.colors = [
            UIColor.black.withAlphaComponent(0.0).cgColor,
            UIColor.black.withAlphaComponent(pressed ? 0.10 : 0.0).cgColor,
            palette.capShadow.withAlphaComponent(pressed ? 0.22 : 0.0).cgColor
        ]
        layer.shadowOpacity = pressed ? 0.12 : 0.28
        layer.shadowOffset = CGSize(width: 0, height: pressed ? bounds.height * 0.025 : bounds.height * 0.065)
        CATransaction.commit()
    }

    static func roundedFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}
