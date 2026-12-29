import UIKit
import QuartzCore

/// Connects the board to the text input, the audio engine, the transport
/// (record / play / stop / beat) and the recording files.
final class SynthBoardController: NSObject, SynthBoardViewDelegate {
    let board: SynthBoardView
    let audio: SynthAudioEngine

    /// Text sinks. The keyboard extension sends these to textDocumentProxy;
    /// the host app sends them to its own text field.
    var onInsert: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onNextKeyboard: (() -> Void)?
    var onSoundChange: ((Bool) -> Void)?

    private(set) var sequence: [SynthTypedChar] = []
    private var nextID = 0
    private(set) var currentVoice = 0

    private(set) var isRecording = false
    private(set) var isPlaying = false
    private(set) var isBeatOn = false
    private var recordingStartIndex: Int?
    private var lastKeyTime: CFTimeInterval = 0

    // Transport clock, measured in 16th-note steps.
    private var driver: Timer?
    private var clockStart: CFTimeInterval = 0
    private var nextBeatStep = 0
    private var timeline: SynthTimeline = .empty
    private var loopBase = 0
    private var nextEventIndex = 0
    private var isDemoPhrase = false
    private var demoNextIndex = 0

    private let demoPhrase: [(birdIndex: Int, slot: Double, note: Int, voice: Int)] = [
        (2, -5.15, 3, 1),
        (1, -3.5, 11, 2),
        (0, -2.35, 9, 0),
        (3, -1.1, 5, 3)
    ]

    private let keyHaptic = UIImpactFeedbackGenerator(style: .light)
    private let softHaptic = UISelectionFeedbackGenerator()

    static let soundDefaultsKey = "synthboard.soundOn"

    init(palette: BoardPalette, soundOn: Bool) {
        board = SynthBoardView(frame: CGRect(x: 0, y: 0, width: 402, height: 330))
        audio = SynthAudioEngine()
        super.init()
        board.delegate = self
        board.setPalette(palette)
        audio.isEnabled = soundOn
        board.setSoundOn(soundOn)
        board.setKnobValues(audio.knobs)
        board.updateState(voice: currentVoice)
        keyHaptic.prepare()
        softHaptic.prepare()
    }

    deinit {
        driver?.invalidate()
        audio.stopAll()
    }

    func setPalette(_ palette: BoardPalette) {
        board.setPalette(palette)
    }

    var stepDuration: CFTimeInterval {
        60.0 / Double(audio.tempoBPM) / 4.0
    }

    // MARK: - Board events

    func board(_ board: SynthBoardView, didEmit event: BoardEvent) {
        switch event {
        case .keyDown:
            audio.playTick(pressed: false)
            keyHaptic.impactOccurred(intensity: 0.55)

        case .keyUp:
            audio.playTick(pressed: true)

        case .character(let text, let noteIndex, let drumKind, let key):
            insertTypedChar(
                text: text, noteIndex: noteIndex, drumKind: drumKind,
                layer: board.layerIndex, key: key
            )

        case .space(let key):
            insertSpaceOrReturn(" ", layer: board.layerIndex, key: key)

        case .returnKey(let key):
            insertSpaceOrReturn("\n", layer: board.layerIndex, key: key)

        case .delete(let isRepeat):
            deleteBackward(isRepeat: isRepeat)

        case .beat(let on):
            setBeat(on)

        case .record:
            toggleRecord()

        case .play:
            startPlayback()

        case .stop:
            stopTransport()

        case .voice(let index):
            currentVoice = max(0, min(3, index))
            board.updateState(voice: currentVoice)
            audio.playNote(noteIndex: 8, voice: currentVoice)
            softHaptic.selectionChanged()

        case .knobTouch(let index):
            audio.playTick(pressed: false)
            softHaptic.selectionChanged()
            _ = index

        case .knobChange(let index, let value):
            audio.knobs[index] = value

        case .knobReset(let index, let value):
            audio.knobs[index] = value

        case .knobRelease:
            audio.playTick(pressed: true)

        case .globe:
            onNextKeyboard?()

        case .sound(let on):
            audio.isEnabled = on
            UserDefaults.standard.set(on, forKey: Self.soundDefaultsKey)
            onSoundChange?(on)
        }
    }

    // MARK: - Typing

    private func insertTypedChar(text: String, noteIndex: Int?, drumKind: Int?, layer: Int, key: BoardKey) {
        let now = CACurrentMediaTime()

        // While recording, the previous note's length is the gap until this key.
        if isRecording, let last = sequence.last, !last.isSpaceOrNewline, lastKeyTime > 0 {
            let gap = max(1, min(6, Int(((now - lastKeyTime) / stepDuration).rounded())))
            sequence[sequence.count - 1].gapSteps = gap
        }
        lastKeyTime = now

        let typed = SynthTypedChar(
            id: nextID, text: text, gapSteps: 1, voice: currentVoice,
            noteIndex: noteIndex,
            drumKind: drumKind ?? KeyboardLayout.drumKind(for: text),
            layer: layer, addedAt: now
        )
        nextID += 1
        sequence.append(typed)
        onInsert?(text)
        board.setSequence(sequence)

        if let noteIndex {
            audio.playNote(noteIndex: noteIndex, voice: currentVoice)
        } else if let drum = typed.drumKind {
            audio.playDrum(kind: drum, velocity: 1.0)
        } else {
            _ = key
        }

        refreshPlaybackAfterEdit()
    }

    private func insertSpaceOrReturn(_ text: String, layer: Int, key: BoardKey) {
        let now = CACurrentMediaTime()
        let chordIndex = wordCount() % 4

        if isRecording, let last = sequence.last, !last.isSpaceOrNewline, lastKeyTime > 0 {
            let gap = max(1, min(6, Int(((now - lastKeyTime) / stepDuration).rounded())))
            sequence[sequence.count - 1].gapSteps = gap
        }
        lastKeyTime = now

        let typed = SynthTypedChar(
            id: nextID, text: text, gapSteps: 1, voice: currentVoice,
            noteIndex: nil, drumKind: nil, layer: layer, addedAt: now
        )
        nextID += 1
        sequence.append(typed)
        onInsert?(text)
        board.setSequence(sequence)
        audio.playChord(index: chordIndex)
        _ = key
        refreshPlaybackAfterEdit()
    }

    private func wordCount() -> Int {
        let joined = sequence.map(\.text).joined()
        return joined.split(whereSeparator: { $0.isWhitespace }).count
    }

    private func deleteBackward(isRepeat: Bool) {
        onDelete?()
        if !sequence.isEmpty {
            sequence.removeLast()
            audio.playUndo()
            board.setSequence(sequence)
        }
        if isRepeat { softHaptic.selectionChanged() }
        refreshPlaybackAfterEdit()
    }

    // MARK: - Transport state

    private func setBeat(_ on: Bool) {
        let wasIdle = !isPlaying && !isRecording && !isBeatOn
        isBeatOn = on
        if on && wasIdle {
            resetClock()
        }
        board.updateState(recording: isRecording, playing: isPlaying, beat: isBeatOn, voice: currentVoice)
        updateDriver()
    }

    private func toggleRecord() {
        if isRecording {
            finishRecordingAndSave()
            isRecording = false
            recordingStartIndex = nil
            isPlaying = false
            audio.stopAll()
            board.updateState(recording: false, playing: false, beat: isBeatOn, voice: currentVoice)
            if !isBeatOn {
                stopDriver()
            }
            return
        }

        if isPlaying {
            isPlaying = false
            audio.stopAll()
        }
        isRecording = true
        recordingStartIndex = sequence.count
        resetClock()
        board.updateState(recording: true, playing: false, beat: isBeatOn, voice: currentVoice)
    }

    private func startPlayback() {
        if isRecording {
            finishRecordingAndSave()
            isRecording = false
            recordingStartIndex = nil
        }

        audio.stopAll()
        timeline = SynthTimelineBuilder.build(from: sequence)
        isDemoPhrase = !timeline.hasNotes
        isPlaying = true
        loopBase = 0
        nextEventIndex = 0
        demoNextIndex = 0
        resetClock()
        board.updateState(recording: false, playing: true, beat: isBeatOn, voice: currentVoice)
    }

    private func stopTransport() {
        if isRecording {
            finishRecordingAndSave()
            recordingStartIndex = nil
        }
        isRecording = false
        isPlaying = false
        audio.stopAll()
        board.updateState(recording: false, playing: false, beat: isBeatOn, voice: currentVoice)
        if !isBeatOn {
            stopDriver()
        }
    }

    private func finishRecordingAndSave() {
        guard let start = recordingStartIndex else { return }
        recordingStartIndex = nil
        var slice: [SynthTypedChar] = []
        if start < sequence.count {
            slice = Array(sequence[start...])
        }
        guard slice.contains(where: { !$0.isSpaceOrNewline }) else { return }
        if let url = RecordingStore.save(chars: slice, knobs: audio.knobs) {
            board.showSavedToast(url.lastPathComponent)
        }
    }

    private func refreshPlaybackAfterEdit() {
        guard isPlaying else { return }
        timeline = SynthTimelineBuilder.build(from: sequence)
        if timeline.hasNotes, isDemoPhrase {
            isDemoPhrase = false
            demoNextIndex = 0
        }
        guard !isDemoPhrase else { return }
        let elapsed = (CACurrentMediaTime() - clockStart) / stepDuration
        if timeline.events.isEmpty {
            nextEventIndex = 0
            loopBase = 0
            return
        }
        var base = Int(elapsed / Double(timeline.length)) * timeline.length
        var index = timeline.events.firstIndex(where: { Double($0.at + base) > elapsed }) ?? timeline.events.count
        if index >= timeline.events.count {
            base += timeline.length
            index = 0
        }
        loopBase = base
        nextEventIndex = index
    }


    /// Called when the keyboard leaves the screen: finish any take, stop the
    /// transport clock and release the audio players.
    func suspend() {
        if isRecording {
            finishRecordingAndSave()
            recordingStartIndex = nil
        }
        isRecording = false
        isPlaying = false
        isBeatOn = false
        audio.stopAll()
        stopDriver()
        board.updateState(recording: false, playing: false, beat: false, voice: currentVoice)
    }


    /// Clears the typed sequence and stops all transport. Used by the app's
    /// Clear button so the text card and the board stay in step.
    func resetSession() {
        if isRecording {
            finishRecordingAndSave()
            recordingStartIndex = nil
        }
        isRecording = false
        isPlaying = false
        isBeatOn = false
        audio.stopAll()
        stopDriver()
        sequence.removeAll()
        nextID = 0
        board.setSequence([])
        board.updateState(recording: false, playing: false, beat: false, voice: currentVoice)
    }

    // MARK: - Clock driver

    private func resetClock() {
        clockStart = CACurrentMediaTime()
        nextBeatStep = 0
        loopBase = 0
        nextEventIndex = 0
        demoNextIndex = 0
        startDriverIfNeeded()
    }

    private func updateDriver() {
        if isPlaying || isRecording || isBeatOn {
            startDriverIfNeeded()
            if clockStart == 0 { resetClock() }
        } else {
            stopDriver()
        }
    }

    private func startDriverIfNeeded() {
        guard driver == nil else { return }
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            self?.driverTick()
        }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        driver = timer
    }

    private func stopDriver() {
        driver?.invalidate()
        driver = nil
        clockStart = 0
        nextBeatStep = 0
        loopBase = 0
        nextEventIndex = 0
        demoNextIndex = 0
    }

    private func driverTick() {
        guard isPlaying || isRecording || isBeatOn, clockStart > 0 else { return }
        let now = CACurrentMediaTime()
        let step = stepDuration
        let elapsed = (now - clockStart) / step
        let horizon = elapsed + 0.12 / step

        // Beat pattern, only when the Beat key is on. Recording has no click.
        if isBeatOn {
            var guardCount = 0
            while Double(nextBeatStep) <= horizon, guardCount < 32 {
                let absoluteStep = nextBeatStep
                let time = clockStart + SynthTimelineBuilder.swingStep(absoluteStep) * step
                let delay = max(0, time - now)
                scheduleBeatPattern(step: absoluteStep, delay: delay)
                nextBeatStep += 1
                guardCount += 1
            }
        }

        guard isPlaying else { return }

        if isDemoPhrase {
            if elapsed > 11.5 {
                stopTransport()
                return
            }
            while demoNextIndex < demoPhrase.count, Double(demoNextIndex * 2) <= horizon {
                let phrase = demoPhrase[demoNextIndex]
                let stepIndex = demoNextIndex * 2
                let time = clockStart + SynthTimelineBuilder.swingStep(stepIndex) * step
                let delay = max(0, time - now)
                audio.playNote(noteIndex: phrase.note, voice: phrase.voice, delay: delay)
                let birdIndex = phrase.birdIndex
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.isPlaying else { return }
                    self.board.singInitialBird(index: birdIndex)
                }
                demoNextIndex += 1
            }
            return
        }

        guard !timeline.events.isEmpty else { return }
        var guardCount = 0
        while guardCount < 64 {
            if nextEventIndex >= timeline.events.count {
                loopBase += timeline.length
                nextEventIndex = 0
            }
            let event = timeline.events[nextEventIndex]
            let absoluteStep = event.at + loopBase
            if Double(absoluteStep) > horizon { break }
            let time = clockStart + SynthTimelineBuilder.swingStep(absoluteStep) * step
            let delay = max(0, time - now)
            schedule(event: event, delay: delay)
            nextEventIndex += 1
            guardCount += 1
        }
    }

    private func schedule(event: SynthTimelineEvent, delay: TimeInterval) {
        if let chord = event.chord {
            audio.playChord(index: chord, delay: delay)
        }
        guard let char = event.char, !event.isSpaceEvent, !char.isSpaceOrNewline else { return }

        if let noteIndex = char.noteIndex {
            audio.playNote(noteIndex: noteIndex, voice: char.voice, delay: delay)
        } else if let drum = char.drumKind {
            audio.playDrum(kind: drum, velocity: 1.0, delay: delay)
        }

        if let slot = sequence.firstIndex(where: { $0.id == char.id }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isPlaying else { return }
                self.board.highlightSequenceChar(id: char.id, slot: slot)
            }
        }
    }

    private func scheduleBeatPattern(step: Int, delay: TimeInterval) {
        let m = ((step % 16) + 16) % 16
        if m == 0 || m == 7 || m == 10 {
            audio.playDrum(kind: 0, velocity: m == 7 ? 0.6 : 1.0, delay: delay)
        }
        if m == 4 || m == 12 {
            audio.playDrum(kind: 1, velocity: 1.0, delay: delay)
        }
        if m % 2 == 0 {
            audio.playDrum(kind: m == 14 ? 5 : 2, velocity: m % 4 == 2 ? 1.0 : 0.55, delay: delay)
        } else if m == 15 {
            audio.playDrum(kind: 2, velocity: 0.35, delay: delay)
        }
    }
}
