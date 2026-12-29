import UIKit
import QuartzCore

enum BoardEvent {
    case keyDown(BoardKey)
    case keyUp(BoardKey)
    case character(String, noteIndex: Int?, drumKind: Int?, key: BoardKey)
    case space(BoardKey)
    case returnKey(BoardKey)
    case delete(isRepeat: Bool)
    case beat(Bool)
    case record
    case play
    case stop
    case voice(Int)
    case knobTouch(Int)
    case knobChange(Int, Float)
    case knobReset(Int, Float)
    case knobRelease(Int)
    case globe
    case sound(Bool)
}

protocol SynthBoardViewDelegate: AnyObject {
    func board(_ board: SynthBoardView, didEmit event: BoardEvent)
}

/// The complete hardware keyboard: drawing, multi-touch, knobs, shift/caps,
/// the number layer and the transport buttons.
final class SynthBoardView: UIView {
    weak var delegate: SynthBoardViewDelegate?

    private let backgroundView = BoardBackgroundView()
    private let screenView = ScreenView()
    private var keycapViews: [Int: KeycapView] = [:]
    private var knobViews: [KnobView] = []
    private(set) var knobValues: [Float] = KeyboardLayout.defaultKnobs
    private let globeButton = TrayIconButton(kind: .globe, palette: .day)
    private let soundButton = TrayIconButton(kind: .sound, palette: .day)

    private var palette: BoardPalette = .day
    private(set) var layerIndex = 0
    private(set) var shiftState: ShiftState = .off
    private(set) var isSoundOn = true
    private var activeVoice = 0
    private var isRecording = false
    private var isPlaying = false
    private var isBeatOn = false

    private var lastShiftTap: CFTimeInterval = 0
    private var lastKnobTap: (index: Int, time: CFTimeInterval)?

    private final class TouchInfo {
        var keyID: Int?
        var knobIndex: Int?
        var knobStartValue: Float = 0
        var knobStartPoint: CGPoint = .zero
        var knobMoved = false
        var deleteTimer: Timer?
    }

    private var touchInfos: [ObjectIdentifier: TouchInfo] = [:]
    private var contentRect: CGRect = .zero
    private var scale: CGFloat = 1

    var roundsTopCorners: Bool = true {
        didSet { backgroundView.roundsTopCorners = roundsTopCorners }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        isExclusiveTouch = false

        backgroundView.palette = palette
        backgroundView.roundsTopCorners = roundsTopCorners
        addSubview(backgroundView)

        for key in KeyboardLayout.keys where key.kind == .disc || key.kind == .black {
            let view = KeycapView(key: key, palette: palette)
            keycapViews[key.id] = view
            addSubview(view)
        }

        screenView.palette = palette
        addSubview(screenView)

        for i in 0..<4 {
            let knob = KnobView(index: i)
            knob.palette = palette
            knob.value = knobValues[i]
            knobViews.append(knob)
            addSubview(knob)
        }

        globeButton.palette = palette
        soundButton.palette = palette
        globeButton.addTarget(self, action: #selector(globeTapped), for: .touchUpInside)
        soundButton.addTarget(self, action: #selector(soundTapped), for: .touchUpInside)
        addSubview(globeButton)
        addSubview(soundButton)

        refreshKeycaps()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = min(bounds.width / KeyboardLayout.boardWidth, bounds.height / KeyboardLayout.boardHeight)
        guard s > 0 else { return }
        scale = s
        contentRect = CGRect(
            x: (bounds.width - KeyboardLayout.boardWidth * s) / 2,
            y: (bounds.height - KeyboardLayout.boardHeight * s) / 2,
            width: KeyboardLayout.boardWidth * s,
            height: KeyboardLayout.boardHeight * s
        )
        backgroundView.frame = contentRect

        func mapped(_ rect: CGRect) -> CGRect {
            CGRect(
                x: contentRect.minX + rect.minX * s,
                y: contentRect.minY + rect.minY * s,
                width: rect.width * s,
                height: rect.height * s
            )
        }

        for (id, view) in keycapViews {
            if let key = KeyboardLayout.key(id: id) {
                view.frame = mapped(KeyboardLayout.capRect(for: key))
            }
        }
        if let screenKey = KeyboardLayout.key(id: KeyboardLayout.screenKeyID) {
            screenView.frame = mapped(KeyboardLayout.tileRect(for: screenKey))
        }
        for (i, knob) in knobViews.enumerated() where i < KeyboardLayout.knobKeyIDs.count {
            if let key = KeyboardLayout.key(id: KeyboardLayout.knobKeyIDs[i]) {
                knob.unit = KeyboardLayout.unit * s
                knob.frame = mapped(KeyboardLayout.tileRect(for: key))
            }
        }
        globeButton.frame = mapped(KeyboardLayout.globeHitRect)
        soundButton.frame = mapped(KeyboardLayout.soundHitRect)
    }

    // MARK: - Public state

    func setPalette(_ palette: BoardPalette) {
        self.palette = palette
        backgroundView.palette = palette
        screenView.palette = palette
        for knob in knobViews { knob.palette = palette }
        globeButton.palette = palette
        soundButton.palette = palette
        refreshKeycaps()
    }

    func setSoundOn(_ on: Bool, notify: Bool = false) {
        isSoundOn = on
        soundButton.isIconOn = on
        soundButton.accessibilityValue = on ? "On" : "Off"
        soundButton.accessibilityLabel = on ? "Sound on" : "Sound off"
        if notify {
            delegate?.board(self, didEmit: .sound(on))
        }
    }

    func setKnobValues(_ values: [Float]) {
        for i in 0..<min(4, values.count) {
            knobValues[i] = max(0, min(1, values[i]))
            knobViews[i].value = knobValues[i]
        }
    }

    func updateState(
        recording: Bool? = nil,
        playing: Bool? = nil,
        beat: Bool? = nil,
        voice: Int? = nil
    ) {
        if let recording { isRecording = recording }
        if let playing { isPlaying = playing }
        if let beat { isBeatOn = beat }
        if let voice { activeVoice = max(0, min(3, voice)) }
        refreshKeycaps()
        screenView.voice = activeVoice
        screenView.setTransport(recording: isRecording, playing: isPlaying, beat: isBeatOn)
    }

    func setSequence(_ chars: [SynthTypedChar], cursorSlot: Double? = nil) {
        screenView.setSequence(chars, cursorSlot: cursorSlot)
    }

    func highlightSequenceChar(id: Int, slot: Int) {
        screenView.highlight(id: id, slot: slot)
    }

    func singInitialBird(index: Int) {
        screenView.singInitialBird(index: index)
    }

    func showSavedToast(_ name: String) {
        screenView.showSavedToast(name)
    }

    private func refreshKeycaps() {
        for (id, view) in keycapViews {
            guard let key = KeyboardLayout.key(id: id) else { continue }
            view.update(
                palette: palette,
                layerIndex: layerIndex,
                shiftState: shiftState,
                activeVoice: activeVoice,
                isRecording: isRecording,
                isPlaying: isPlaying,
                isBeatOn: isBeatOn
            )
            _ = key
        }
    }

    // MARK: - Buttons

    @objc private func globeTapped() {
        delegate?.board(self, didEmit: .globe)
    }

    @objc private func soundTapped() {
        setSoundOn(!isSoundOn, notify: true)
    }

    // MARK: - Touches

    private func baseLocation(of touch: UITouch) -> CGPoint {
        let point = touch.location(in: self)
        guard scale > 0 else { return .zero }
        return CGPoint(
            x: (point.x - contentRect.minX) / scale,
            y: (point.y - contentRect.minY) / scale
        )
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            if touchInfos[key] != nil { continue }
            let info = TouchInfo()
            touchInfos[key] = info
            let viewPoint = touch.location(in: self)
            guard contentRect.contains(viewPoint) else { continue }
            let base = baseLocation(of: touch)
            guard let hit = KeyboardLayout.key(at: base) else { continue }
            if let knobIndex = hit.knobIndex {
                beginKnob(knobIndex, at: base, info: info)
            } else {
                pressKey(hit, info: info)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let info = touchInfos[ObjectIdentifier(touch)] else { continue }
            let base = baseLocation(of: touch)
            if let knobIndex = info.knobIndex {
                let dx = base.x - info.knobStartPoint.x
                let dy = base.y - info.knobStartPoint.y
                let delta = Float((dx - dy) / (KeyboardLayout.unit * 3.2))
                let newValue = max(0, min(1, info.knobStartValue + delta))
                if abs(newValue - knobValues[knobIndex]) > 0.0004 {
                    knobValues[knobIndex] = newValue
                    knobViews[knobIndex].value = newValue
                    info.knobMoved = true
                    screenView.showKnobHUD(index: knobIndex, value: newValue)
                    delegate?.board(self, didEmit: .knobChange(knobIndex, newValue))
                }
            } else {
                // Sliding a finger from one key to another works like a normal
                // phone keyboard: the old key lifts and the new key presses.
                let hit = KeyboardLayout.key(at: base)
                let newID = hit?.id
                if newID != info.keyID {
                    releaseKey(info: info, animated: true, emitKeyUp: true)
                    if let hit, hit.knobIndex == nil {
                        pressKey(hit, info: info)
                    }
                }
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches)
    }

    private func finishTouches(_ touches: Set<UITouch>) {
        for touch in touches {
            guard let info = touchInfos.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            if let knobIndex = info.knobIndex {
                delegate?.board(self, didEmit: .knobRelease(knobIndex))
            } else {
                releaseKey(info: info, animated: true, emitKeyUp: true)
            }
        }
    }

    private func beginKnob(_ index: Int, at base: CGPoint, info: TouchInfo) {
        info.knobIndex = index
        info.knobStartValue = knobValues[index]
        info.knobStartPoint = base
        info.knobMoved = false
        delegate?.board(self, didEmit: .knobTouch(index))

        let now = CACurrentMediaTime()
        if let last = lastKnobTap, last.index == index, now - last.time < 0.35 {
            lastKnobTap = nil
            resetKnob(index, info: info)
        } else {
            lastKnobTap = (index, now)
            screenView.showKnobHUD(index: index, value: knobValues[index])
        }
    }

    private func resetKnob(_ index: Int, info: TouchInfo) {
        let value = KeyboardLayout.defaultKnobs[index]
        knobValues[index] = value
        info.knobStartValue = value
        knobViews[index].value = value
        screenView.showKnobHUD(index: index, value: value)
        delegate?.board(self, didEmit: .knobReset(index, value))
    }

    private func pressKey(_ key: BoardKey, info: TouchInfo) {
        info.keyID = key.id
        keycapViews[key.id]?.setPressed(true, animated: true)
        delegate?.board(self, didEmit: .keyDown(key))

        switch key.action {
        case .shift:
            let now = CACurrentMediaTime()
            if shiftState == .locked {
                shiftState = .off
            } else if now - lastShiftTap < 0.32 {
                shiftState = .locked
            } else {
                shiftState = .once
            }
            lastShiftTap = now
            refreshKeycaps()

        case .mode:
            layerIndex = layerIndex == 0 ? 1 : 0
            refreshKeycaps()

        case .letter:
            let shiftOn = layerIndex == 0 && shiftState.isActive
            if let output = KeyboardLayout.typedOutput(for: key, layer: layerIndex, shiftOn: shiftOn) {
                delegate?.board(self, didEmit: .character(
                    output.text, noteIndex: output.noteIndex, drumKind: output.drumKind, key: key
                ))
            }
            if layerIndex == 0, shiftState == .once {
                shiftState = .off
                refreshKeycaps()
            }

        case .space:
            delegate?.board(self, didEmit: .space(key))

        case .returnKey:
            delegate?.board(self, didEmit: .returnKey(key))

        case .delete:
            delegate?.board(self, didEmit: .delete(isRepeat: false))
            info.deleteTimer?.invalidate()
            info.deleteTimer = makeTimer(interval: 0.42, repeats: false) { [weak self, weak info] in
                guard let self, let info, info.keyID == key.id else { return }
                self.delegate?.board(self, didEmit: .delete(isRepeat: true))
                info.deleteTimer = self.makeTimer(interval: 0.07, repeats: true) { [weak self, weak info] in
                    guard let self, let info, info.keyID == key.id else { return }
                    self.delegate?.board(self, didEmit: .delete(isRepeat: true))
                }
            }

        case .beat:
            isBeatOn.toggle()
            refreshKeycaps()
            delegate?.board(self, didEmit: .beat(isBeatOn))

        case .record:
            delegate?.board(self, didEmit: .record)

        case .play:
            delegate?.board(self, didEmit: .play)

        case .stop:
            delegate?.board(self, didEmit: .stop)

        case .voice(let index):
            activeVoice = index
            refreshKeycaps()
            delegate?.board(self, didEmit: .voice(index))

        case .none:
            break
        }
    }

    private func releaseKey(info: TouchInfo, animated: Bool, emitKeyUp: Bool) {
        guard let id = info.keyID else { return }
        info.deleteTimer?.invalidate()
        info.deleteTimer = nil
        info.keyID = nil
        keycapViews[id]?.setPressed(false, animated: animated)
        if emitKeyUp, let key = KeyboardLayout.key(id: id) {
            delegate?.board(self, didEmit: .keyUp(key))
        }
    }

    private func makeTimer(interval: TimeInterval, repeats: Bool, block: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
