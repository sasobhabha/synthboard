import AVFoundation
import Foundation
import QuartzCore

/// Native port of the keyboard-synth audio engine.
///
/// Every sound is synthesised into a PCM buffer with the same oscillator,
/// envelope, drum and chord recipes as the web page. Buffers play through a
/// pool of AVAudioPlayerNodes, then pass through the same tone, echo and
/// reverb controls as the four knobs.
final class SynthAudioEngine {
    private let engine = AVAudioEngine()
    private let voiceMixer = AVAudioMixerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 1)
    private let delay = AVAudioUnitDelay()
    private let reverb = AVAudioUnitReverb()

    private var players: [AVAudioPlayerNode] = []
    private let playerCount = 20
    private var nextPlayerIndex = 0

    private var format: AVAudioFormat
    private var sampleRate: Double
    private var graphBuilt = false

    private enum BufferKey: Hashable {
        case note(voice: Int, noteIndex: Int)
        case drum(kind: Int, velocityPercent: Int)
        case chord(index: Int)
        case tick(pressed: Bool)
        case undo
    }

    private var cache: [BufferKey: AVAudioPCMBuffer] = [:]
    private var cacheOrder: [BufferKey] = []
    private var cacheBytes = 0
    private let maxCacheBytes = 14_000_000

    var isEnabled: Bool = true {
        didSet {
            if graphBuilt {
                engine.mainMixerNode.outputVolume = isEnabled ? 0.85 : 0
                if isEnabled { _ = ensureRunning() }
            }
        }
    }

    /// TONE, ECHO, SPACE, TEMPO. Values are clamped to 0...1.
    var knobs: [Float] = KeyboardLayout.defaultKnobs {
        didSet { applyKnobs() }
    }

    var tempoBPM: Int {
        let value = Double(knobs.indices.contains(3) ? knobs[3] : 0.5)
        return max(60, min(140, Int((60 + value * 80).rounded())))
    }

    init() {
        let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let rate = hardwareRate > 8_000 ? hardwareRate : 44_100
        sampleRate = rate
        format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        reverb.loadFactoryPreset(.mediumHall)
        applyKnobs()
    }

    deinit {
        engine.stop()
    }

    // MARK: - Graph

    private func buildGraphIfNeeded() {
        guard !graphBuilt else { return }

        engine.attach(voiceMixer)
        engine.attach(eq)
        engine.attach(delay)
        engine.attach(reverb)

        for _ in 0..<playerCount {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: voiceMixer, format: format)
            players.append(player)
        }

        engine.connect(voiceMixer, to: eq, format: format)
        engine.connect(eq, to: delay, format: format)
        engine.connect(delay, to: reverb, format: format)
        engine.connect(reverb, to: engine.mainMixerNode, format: format)

        graphBuilt = true
        engine.mainMixerNode.outputVolume = isEnabled ? 0.85 : 0
        applyKnobs()
    }

    private func applyKnobs() {
        let tone = Float(max(0, min(1, knobs.indices.contains(0) ? knobs[0] : 0.62)))
        let echo = Float(max(0, min(1, knobs.indices.contains(1) ? knobs[1] : 0.30)))
        let space = Float(max(0, min(1, knobs.indices.contains(2) ? knobs[2] : 0.35)))

        let cutoff = 260.0 * pow(2.0, Double(tone) * 6.1)
        let band = eq.bands[0]
        band.filterType = .lowPass
        band.frequency = Float(min(cutoff, sampleRate * 0.44))
        band.bandwidth = max(0.15, min(4.0, Float(4.0 / (0.8 + (1.0 - Double(tone)) * 3.5))))
        band.bypass = false

        let bpm = Double(tempoBPM)
        delay.delayTime = (60.0 / bpm) * 0.75
        delay.feedback = echo * 68.0
        delay.wetDryMix = echo * 75.0
        delay.lowPassCutoff = 4200

        reverb.wetDryMix = space * 95.0
    }

    @discardableResult
    private func ensureRunning() -> Bool {
        guard isEnabled else { return false }
        if engine.isRunning { return true }

        // A music keyboard must be heard even when the ring switch is silent,
        // so use the playback category. Mixing keeps other audio playing.
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true, options: [])
        } catch {
            NSLog("SynthAudio: audio session error \(error.localizedDescription)")
        }

        // Read the hardware rate only after the session is active, then build
        // the graph and buffers at that rate.
        if !graphBuilt {
            let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
            if hardwareRate > 8_000, abs(hardwareRate - sampleRate) > 1 {
                sampleRate = hardwareRate
                format = AVAudioFormat(standardFormatWithSampleRate: hardwareRate, channels: 2)!
                cache.removeAll()
                cacheOrder.removeAll()
                cacheBytes = 0
            }
            buildGraphIfNeeded()
        }

        engine.prepare()
        do {
            try engine.start()
            return true
        } catch {
            NSLog("SynthAudio: engine start error \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Public sounds

    func playNote(noteIndex: Int, voice: Int, delay: TimeInterval = 0) {
        guard isEnabled else { return }
        schedule(.note(voice: max(0, min(3, voice)), noteIndex: noteIndex), delay: delay)
    }

    /// `velocity` follows the web mixer's `x` argument (1 is the normal hit).
    func playDrum(kind: Int, velocity: Float = 1.0, delay: TimeInterval = 0) {
        guard isEnabled else { return }
        let percent = Int((max(0.05, velocity) * 100).rounded())
        schedule(.drum(kind: max(0, min(5, kind)), velocityPercent: percent), delay: delay)
    }

    func playChord(index: Int, delay: TimeInterval = 0) {
        guard isEnabled else { return }
        schedule(.chord(index: ((index % 4) + 4) % 4), delay: delay)
    }

    func playTick(pressed: Bool, delay: TimeInterval = 0) {
        guard isEnabled else { return }
        schedule(.tick(pressed: pressed), delay: delay)
    }

    func playUndo() {
        guard isEnabled else { return }
        schedule(.undo, delay: 0)
    }

    func stopAll() {
        for player in players where player.isPlaying {
            player.stop()
        }
    }

    // MARK: - Scheduling

    private func nextPlayer() -> AVAudioPlayerNode {
        if let free = players.firstIndex(where: { !$0.isPlaying }) {
            nextPlayerIndex = (free + 1) % players.count
            return players[free]
        }
        let player = players[nextPlayerIndex]
        nextPlayerIndex = (nextPlayerIndex + 1) % players.count
        return player
    }

    private func schedule(_ key: BufferKey, delay: TimeInterval) {
        guard ensureRunning(), let buffer = cachedBuffer(for: key) else { return }
        let player = nextPlayer()
        if player.isPlaying { player.stop() }
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        if delay > 0.004 {
            let hostTime = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: delay)
            player.play(at: AVAudioTime(hostTime: hostTime))
        } else {
            player.play()
        }
    }

    // MARK: - Buffer cache

    private func cachedBuffer(for key: BufferKey) -> AVAudioPCMBuffer? {
        if let existing = cache[key] { return existing }
        guard let buffer = makeBuffer(for: key) else { return nil }
        let bytes = Int(buffer.frameLength) * 2 * MemoryLayout<Float>.size
        cache[key] = buffer
        cacheOrder.append(key)
        cacheBytes += bytes
        while cacheBytes > maxCacheBytes, let oldest = cacheOrder.first {
            cacheOrder.removeFirst()
            if let removed = cache.removeValue(forKey: oldest) {
                cacheBytes -= Int(removed.frameLength) * 2 * MemoryLayout<Float>.size
            }
        }
        return buffer
    }

    private func makeBuffer(for key: BufferKey) -> AVAudioPCMBuffer? {
        let mono: [Float]
        let pan: Float

        switch key {
        case .note(let voice, let noteIndex):
            mono = SynthDSP.voice(voice: voice, noteIndex: noteIndex, sampleRate: sampleRate)
            pan = Float((Double(noteIndex) / 15.0 - 0.5) * 0.7)
        case .drum(let kind, let velocityPercent):
            mono = SynthDSP.drum(kind: kind, velocity: Float(velocityPercent) / 100.0, sampleRate: sampleRate)
            pan = 0
        case .chord(let index):
            mono = SynthDSP.chord(index: index, sampleRate: sampleRate)
            pan = 0
        case .tick(let pressed):
            mono = SynthDSP.tick(pressed: pressed, sampleRate: sampleRate)
            pan = 0
        case .undo:
            mono = SynthDSP.undo(sampleRate: sampleRate)
            pan = 0
        }

        guard !mono.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(mono.count)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(mono.count)

        let angle = (Double(pan) + 1.0) * Double.pi / 4.0
        let gainL = Float(cos(angle))
        let gainR = Float(sin(angle))
        for i in 0..<mono.count {
            let value = SynthDSP.softClip(mono[i])
            channels[0][i] = value * gainL
            channels[1][i] = value * gainR
        }
        return buffer
    }
}

// MARK: - Synthesis

enum SynthDSP {
    private static let semitoneOffsets = [0, 3, 5, 7, 10]
    private static let chordNotes = [
        [41, 60, 64, 67, 69],
        [43, 59, 62, 67, 69],
        [40, 59, 62, 64, 67],
        [45, 60, 64, 67, 71]
    ]

    static func softClip(_ x: Float) -> Float {
        tanh(x * 1.9) * 0.94
    }

    static func midi(forNoteIndex index: Int) -> Int {
        let safe = max(0, index)
        return 52 + 12 * (safe / 5) + semitoneOffsets[safe % 5]
    }

    static func frequency(forMIDI midi: Int) -> Double {
        440.0 * pow(2.0, Double(midi - 69) / 12.0)
    }

    static func frequency(forNoteIndex index: Int) -> Double {
        frequency(forMIDI: midi(forNoteIndex: index))
    }

    private static func envelope(time: Double, attack: Double, peak: Double, tau: Double) -> Double {
        if time < 0 { return 0 }
        if time < attack { return peak * (time / max(attack, 0.00001)) }
        return peak * exp(-(time - attack) / tau)
    }

    private static func polyBlep(_ phase: Double, _ increment: Double) -> Double {
        let dt = abs(increment)
        guard dt > 0.000001 else { return 0 }
        if phase < dt {
            let t = phase / dt
            return t + t - t * t - 1
        } else if phase > 1 - dt {
            let t = (phase - 1) / dt
            return t * t + t + t + 1
        }
        return 0
    }

    private static func saw(phase: Double, increment: Double) -> Double {
        2 * phase - 1 - polyBlep(phase, increment)
    }

    private static func square(phase: Double, increment: Double) -> Double {
        var value = phase < 0.5 ? 1.0 : -1.0
        value += polyBlep(phase, increment)
        var shifted = phase + 0.5
        if shifted >= 1 { shifted -= 1 }
        value -= polyBlep(shifted, increment)
        return value
    }

    private static func triangle(phase: Double) -> Double {
        4 * abs(phase - 0.5) - 1
    }

    struct RNG {
        var state: UInt64
        init(seed: UInt64) {
            state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
        }
        mutating func next() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let value = Float((state >> 40) & 0xFF_FFFF) / Float(0xFF_FFFF)
            return value * 2 - 1
        }
    }

    struct Biquad {
        enum Kind { case lowpass, highpass, bandpass }
        var b0: Float = 1
        var b1: Float = 0
        var b2: Float = 0
        var a1: Float = 0
        var a2: Float = 0
        var z1: Float = 0
        var z2: Float = 0

        init(kind: Kind, frequency: Double, q: Double, sampleRate: Double) {
            let w0 = 2 * Double.pi * min(max(frequency, 10), sampleRate * 0.45) / sampleRate
            let cosW = cos(w0)
            let sinW = sin(w0)
            let alpha = sinW / (2 * max(q, 0.05))
            var B0 = 0.0, B1 = 0.0, B2 = 0.0
            var A0 = 1.0, A1 = 0.0, A2 = 0.0
            switch kind {
            case .lowpass:
                B0 = (1 - cosW) / 2; B1 = 1 - cosW; B2 = (1 - cosW) / 2
                A0 = 1 + alpha; A1 = -2 * cosW; A2 = 1 - alpha
            case .highpass:
                B0 = (1 + cosW) / 2; B1 = -(1 + cosW); B2 = (1 + cosW) / 2
                A0 = 1 + alpha; A1 = -2 * cosW; A2 = 1 - alpha
            case .bandpass:
                B0 = alpha; B1 = 0; B2 = -alpha
                A0 = 1 + alpha; A1 = -2 * cosW; A2 = 1 - alpha
            }
            b0 = Float(B0 / A0)
            b1 = Float(B1 / A0)
            b2 = Float(B2 / A0)
            a1 = Float(A1 / A0)
            a2 = Float(A2 / A0)
        }

        mutating func process(_ x: Float) -> Float {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    // MARK: Voices

    static func voice(voice: Int, noteIndex: Int, sampleRate: Double) -> [Float] {
        switch voice {
        case 0: return keysVoice(noteIndex: noteIndex, sampleRate: sampleRate)
        case 1: return wavesVoice(noteIndex: noteIndex, sampleRate: sampleRate)
        case 2: return pluckVoice(noteIndex: noteIndex, sampleRate: sampleRate)
        default: return birdsVoice(noteIndex: noteIndex, sampleRate: sampleRate)
        }
    }

    private static func keysVoice(noteIndex: Int, sampleRate: Double) -> [Float] {
        let f = frequency(forNoteIndex: noteIndex)
        let duration = 2.4
        let count = Int(duration * sampleRate)
        var output = [Float](repeating: 0, count: count)
        var phase = 0.0
        let twoPi = 2 * Double.pi

        for i in 0..<count {
            let t = Double(i) / sampleRate
            let mod1 = 1.5 * exp(-t / 0.16) * sin(twoPi * f * t)
            let mod2 = 1.1 * exp(-t / 0.035) * sin(twoPi * 7.01 * f * t)
            let instant = f * (1 + mod1 + mod2)
            phase += twoPi * instant / sampleRate
            let env = envelope(time: t, attack: 0.003, peak: 0.26, tau: 0.34)
            output[i] = Float(sin(phase) * env)
        }
        return output
    }

    private static func wavesVoice(noteIndex: Int, sampleRate: Double) -> [Float] {
        let midiValue = midi(forNoteIndex: noteIndex) - 12
        let f = frequency(forMIDI: midiValue)
        let duration = 2.0
        let count = Int(duration * sampleRate)
        var output = [Float](repeating: 0, count: count)

        let f1 = f * pow(2.0, -7.0 / 1200.0)
        let f2 = f * pow(2.0, 8.0 / 1200.0)
        let f3 = 2 * f * pow(2.0, 2.0 / 1200.0)
        let inc1 = f1 / sampleRate
        let inc2 = f2 / sampleRate
        let inc3 = f3 / sampleRate
        var p1 = 0.0, p2 = 0.0, p3 = 0.0

        // TPT state-variable lowpass with the web filter's envelope.
        var ic1 = 0.0, ic2 = 0.0
        let qDamping = 1.0 / 4.0

        for i in 0..<count {
            let t = Double(i) / sampleRate
            let cutoff: Double
            if t <= 0.05 {
                cutoff = f * 1.5 + (f * 9 - f * 1.5) * (t / 0.05)
            } else {
                cutoff = f * 2 + (f * 9 - f * 2) * exp(-(t - 0.05) / 0.18)
            }
            let clampedCutoff = min(max(cutoff, 40), sampleRate * 0.44)
            let g = tan(Double.pi * clampedCutoff / sampleRate)
            let a1 = 1.0 / (1.0 + g * (g + qDamping))
            let a2 = g * a1
            let a3 = g * a2

            let input = saw(phase: p1, increment: inc1) + saw(phase: p2, increment: inc2) + square(phase: p3, increment: inc3) * 0.7
            let v3 = input - ic2
            let v1 = a1 * ic1 + a2 * v3
            let v2 = ic2 + a2 * ic1 + a3 * v3
            ic1 = 2 * v1 - ic1
            ic2 = 2 * v2 - ic2

            p1 += inc1; if p1 >= 1 { p1 -= 1 }
            p2 += inc2; if p2 >= 1 { p2 -= 1 }
            p3 += inc3; if p3 >= 1 { p3 -= 1 }

            let env = envelope(time: t, attack: 0.012, peak: 0.15, tau: 0.3)
            output[i] = Float(v2 * env)
        }
        return output
    }

    private static func pluckVoice(noteIndex: Int, sampleRate: Double) -> [Float] {
        let f = frequency(forNoteIndex: noteIndex)
        let duration = 1.7
        let count = Int(duration * sampleRate)
        var output = [Float](repeating: 0, count: count)
        let period = max(2, Int((sampleRate / f).rounded()))
        var ring = [Float](repeating: 0, count: period)
        var rng = RNG(seed: UInt64(noteIndex + 31) &* 0x9E37_79B9)
        var low: Float = 0
        for i in 0..<period {
            low += (rng.next() - low) * 0.62
            ring[i] = low
        }
        var index = 0
        var previous = ring[period - 1]
        for i in 0..<count {
            let current = ring[index]
            let next = (current * 0.52 + previous * 0.48) * 0.9965
            ring[index] = next
            previous = current
            index = (index + 1) % period
            let t = Double(i) / sampleRate
            let fade = t > 1.1 ? exp(-(t - 1.1) / 0.15) : 1.0
            output[i] = current * 0.62 * Float(fade)
        }
        return output
    }

    private static func birdsVoice(noteIndex: Int, sampleRate: Double) -> [Float] {
        let base = frequency(forNoteIndex: noteIndex + 24)
        let duration = 0.6
        let count = Int(duration * sampleRate)
        var output = [Float](repeating: 0, count: count)
        let twoPi = 2 * Double.pi
        var phase1 = 0.0
        var phase2 = 0.0

        for i in 0..<count {
            let t = Double(i) / sampleRate

            // First chirp: up then back down, with 27 Hz vibrato.
            let base1: Double
            if t < 0.045 {
                base1 = base * (0.72 + (1.05 - 0.72) * (t / 0.045))
            } else if t < 0.075 {
                base1 = base * (1.05 + (1.0 - 1.05) * ((t - 0.045) / 0.03))
            } else {
                base1 = base
            }
            var instant1 = base1
            if t >= 0.05 {
                instant1 += 0.045 * base * sin(twoPi * 27 * (t - 0.05))
            }
            phase1 += twoPi * instant1 / sampleRate
            var sample = sin(phase1) * envelope(time: t, attack: 0.012, peak: 0.13, tau: 0.075)

            // Second, shorter chirp starting 110 ms later.
            let t2 = t - 0.11
            if t2 >= 0 && t2 < 0.39 {
                let base2: Double
                if t2 < 0.09 {
                    base2 = base * 1.12 * pow(0.9 / 1.12, t2 / 0.09)
                } else {
                    base2 = base * 0.9
                }
                phase2 += twoPi * base2 / sampleRate
                sample += sin(phase2) * envelope(time: t2, attack: 0.008, peak: 0.08, tau: 0.05)
            }
            output[i] = Float(sample)
        }
        return output
    }

    // MARK: Drums

    static func drum(kind: Int, velocity: Float, sampleRate: Double) -> [Float] {
        let amplitude = Double(velocity) * 1.9
        let durations: [Double] = [0.6, 0.36, 0.16, 0.15, 0.44, 0.66]
        let duration = durations[max(0, min(kind, durations.count - 1))]
        let count = Int(duration * sampleRate)
        var output = [Float](repeating: 0, count: count)
        let twoPi = 2 * Double.pi
        var rng = RNG(seed: UInt64(kind + 7) &* 0x9E37_79B9)

        switch kind {
        case 0: // Kick
            var phase = 0.0
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let freq = t < 0.09 ? 135.0 * pow(46.0 / 135.0, t / 0.09) : 46.0
                phase += twoPi * freq / sampleRate
                let env = envelope(time: t, attack: 0.002, peak: 0.75 * amplitude, tau: 0.095)
                output[i] = Float(sin(phase) * env)
            }
        case 1: // Snare
            var noiseFilter = Biquad(kind: .bandpass, frequency: 1900, q: 0.7, sampleRate: sampleRate)
            var noiseLP = Biquad(kind: .lowpass, frequency: 9000, q: 0.7, sampleRate: sampleRate)
            var phase = 0.0
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let noise = Double(noiseFilter.process(noiseLP.process(rng.next())))
                let noiseEnv = envelope(time: t, attack: 0.001, peak: 0.34 * amplitude, tau: 0.055)
                let tone = sin(twoPi * 190 * t) * envelope(time: t, attack: 0.001, peak: 0.16 * amplitude, tau: 0.045)
                phase += twoPi * 190 / sampleRate
                output[i] = Float(noise * noiseEnv + tone)
            }
        case 2: // Closed hat
            var filter = Biquad(kind: .highpass, frequency: 7600, q: 0.8, sampleRate: sampleRate)
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let noise = Double(filter.process(rng.next()))
                output[i] = Float(noise * envelope(time: t, attack: 0.001, peak: 0.13 * amplitude, tau: 0.018))
            }
        case 3: // Rim / tick
            var filter = Biquad(kind: .bandpass, frequency: 1720, q: 6, sampleRate: sampleRate)
            var phase = 0.0
            let inc = 1720.0 / sampleRate
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let raw = square(phase: phase, increment: inc) * 2.0
                let filtered = Double(filter.process(Float(raw)))
                phase += inc; if phase >= 1 { phase -= 1 }
                output[i] = Float(filtered * envelope(time: t, attack: 0.001, peak: 0.2 * amplitude, tau: 0.02))
            }
        case 4: // Clap
            var filter = Biquad(kind: .bandpass, frequency: 1250, q: 1.1, sampleRate: sampleRate)
            let bursts = [0.0, 0.011, 0.023]
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let noise = Double(filter.process(rng.next()))
                var env = 0.0
                for (index, start) in bursts.enumerated() where t >= start {
                    let local = t - start
                    let tau = index == bursts.count - 1 ? 0.06 : 0.006
                    env += envelope(time: local, attack: 0.001, peak: 0.24 * amplitude, tau: tau)
                }
                output[i] = Float(noise * env)
            }
        default: // Open hat
            var filter = Biquad(kind: .highpass, frequency: 6200, q: 0.6, sampleRate: sampleRate)
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let noise = Double(filter.process(rng.next()))
                output[i] = Float(noise * envelope(time: t, attack: 0.002, peak: 0.12 * amplitude, tau: 0.14))
            }
        }
        return output
    }

    // MARK: Chords

    static func chord(index: Int, sampleRate: Double) -> [Float] {
        let safeIndex = ((index % chordNotes.count) + chordNotes.count) % chordNotes.count
        let notes = chordNotes[safeIndex]
        let duration = 4.0
        let count = Int(duration * sampleRate)
        var output = [Float](repeating: 0, count: count)
        let twoPi = 2 * Double.pi

        // Low triangle + sine, through a 420 Hz lowpass.
        let bassFrequency = frequency(forMIDI: notes[0])
        var bassLowpass = Biquad(kind: .lowpass, frequency: 420, q: 1.0, sampleRate: sampleRate)
        var bassPhase = 0.0
        let bassInc = bassFrequency / sampleRate
        let bassLimit = Int(2.6 * sampleRate)

        // Soft arpeggio triangles, 12 ms apart.
        struct Arp {
            let frequency: Double
            let delay: Double
            var phase: Double = 0
            let increment: Double
        }
        var arps: [Arp] = []
        for (i, midiValue) in notes.dropFirst().enumerated() {
            let cents = i % 2 == 1 ? 5.0 : -5.0
            let f = frequency(forMIDI: midiValue) * pow(2.0, cents / 1200.0)
            arps.append(Arp(frequency: f, delay: Double(i) * 0.012, phase: 0, increment: f / sampleRate))
        }

        for i in 0..<count {
            let t = Double(i) / sampleRate
            var sample = 0.0

            if i < bassLimit {
                let tri = triangle(phase: bassPhase)
                let filtered = Double(bassLowpass.process(Float(tri)))
                let env = envelope(time: t, attack: 0.006, peak: 0.34, tau: 0.42)
                sample += (filtered + sin(twoPi * bassFrequency * t)) * env
                bassPhase += bassInc; if bassPhase >= 1 { bassPhase -= 1 }
            }

            for index in arps.indices {
                let local = t - arps[index].delay
                guard local >= 0 else { continue }
                let env = envelope(time: local, attack: 0.05, peak: 0.028, tau: 0.6)
                sample += triangle(phase: arps[index].phase) * env
                arps[index].phase += arps[index].increment
                if arps[index].phase >= 1 { arps[index].phase -= 1 }
            }
            output[i] = Float(sample)
        }

        // The chord call also plays a quiet kick on top.
        let kick = drum(kind: 0, velocity: 0.75, sampleRate: sampleRate)
        for i in 0..<min(count, kick.count) {
            output[i] += kick[i]
        }
        return output
    }

    // MARK: Clicks and undo

    static func tick(pressed: Bool, sampleRate: Double) -> [Float] {
        let duration = pressed ? 0.05 : 0.06
        let count = Int(duration * sampleRate)
        var output = [Float](repeating: 0, count: count)
        let frequency = pressed ? 3900.0 : 2300.0
        let noiseAmp = pressed ? 0.055 : 0.11
        let noiseTau = pressed ? 0.004 : 0.007
        let noiseDuration = 0.04
        var filter = Biquad(kind: .bandpass, frequency: frequency, q: 1.6, sampleRate: sampleRate)
        var rng = RNG(seed: pressed ? 0xBEEF : 0xCAFE)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            var sample = 0.0
            if t < noiseDuration {
                let noise = Double(filter.process(rng.next()))
                sample += noise * envelope(time: t, attack: 0.0008, peak: noiseAmp, tau: noiseTau)
            }
            if !pressed {
                sample += sin(2 * Double.pi * 210 * t) * envelope(time: t, attack: 0.001, peak: 0.09, tau: 0.012)
            }
            output[i] = Float(sample)
        }
        return output
    }

    static func undo(sampleRate: Double) -> [Float] {
        let duration = 0.4
        let count = Int(duration * sampleRate)
        var output = [Float](repeating: 0, count: count)
        let twoPi = 2 * Double.pi
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let freq: Double
            if t < 0.13 {
                freq = 720.0 * pow(170.0 / 720.0, t / 0.13)
            } else {
                freq = 170.0
            }
            phase += twoPi * freq / sampleRate
            let env = envelope(time: t, attack: 0.004, peak: 0.1, tau: 0.05)
            output[i] = Float(triangle(phase: phase / twoPi) * env)
        }
        return output
    }
}
