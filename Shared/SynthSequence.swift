import Foundation

/// One character typed on the board, with the timing and voice needed for
/// playback and for saving a take as an audio file.
struct SynthTypedChar: Identifiable, Equatable {
    let id: Int
    let text: String
    var gapSteps: Int
    let voice: Int
    let noteIndex: Int?
    let drumKind: Int?
    let layer: Int
    let addedAt: CFTimeInterval

    var isSpaceOrNewline: Bool { text == " " || text == "\n" }
    var isNewline: Bool { text == "\n" }
    var isNote: Bool { noteIndex != nil }
    var isPercussion: Bool { !isSpaceOrNewline && noteIndex == nil && drumKind != nil }
}

struct SynthTimelineEvent: Equatable {
    let at: Int
    let chord: Int?
    let char: SynthTypedChar?
    let isSpaceEvent: Bool
    let long: Int
}

struct SynthTimeline: Equatable {
    let events: [SynthTimelineEvent]
    let length: Int
    let hasNotes: Bool

    static let empty = SynthTimeline(events: [], length: 16, hasNotes: false)
}

enum SynthTimelineBuilder {
    /// Mirrors `Et` from the web page.
    static func build(from chars: [SynthTypedChar]) -> SynthTimeline {
        var events: [SynthTimelineEvent] = []
        var step = 0
        var wordIndex = 0
        var freshRun = true

        for char in chars {
            if char.isSpaceOrNewline {
                if !freshRun || char.isNewline {
                    events.append(SynthTimelineEvent(
                        at: step, chord: nil, char: char, isSpaceEvent: true, long: 1
                    ))
                }
                let advance = step + (char.isNewline ? 1 : 0)
                step = Int(ceil(Double(advance) / 4.0)) * 4
                if !freshRun { wordIndex += 1 }
                freshRun = true
                continue
            }

            if freshRun {
                events.append(SynthTimelineEvent(
                    at: step, chord: wordIndex % 4, char: nil, isSpaceEvent: false, long: 4
                ))
                freshRun = false
            }
            events.append(SynthTimelineEvent(
                at: step, chord: nil, char: char, isSpaceEvent: false, long: char.gapSteps
            ))
            step += char.gapSteps
        }

        let length = max(16, Int(ceil(Double(step) / 16.0)) * 16)
        let hasNotes = chars.contains { !$0.isSpaceOrNewline }
        return SynthTimeline(events: events, length: length, hasNotes: hasNotes)
    }

    static func swingStep(_ step: Int) -> Double {
        step % 2 == 1 ? Double(step) + 0.16 : Double(step)
    }

    static func stepDuration(bpm: Double) -> Double {
        60.0 / bpm / 4.0
    }

    static func bpm(forKnob tempo: Float) -> Double {
        Double(max(60, min(140, Int((60 + tempo * 80).rounded()))))
    }
}

/// Renders a recorded sequence of typed characters to stereo PCM that can be
/// written as a WAV file. It uses the same voices, drums, chords, tempo,
/// tone filter, echo and a light stereo reverb as the live engine.
enum SynthOfflineRecorder {
    static func renderStereo(chars: [SynthTypedChar], knobs: [Float], sampleRate: Double) -> [Float] {
        let timeline = SynthTimelineBuilder.build(from: chars)
        guard timeline.hasNotes || timeline.events.contains(where: { $0.chord != nil }) else { return [] }

        let tempoKnob = knobs.indices.contains(3) ? knobs[3] : 0.5
        let bpm = SynthTimelineBuilder.bpm(forKnob: tempoKnob)
        let stepDuration = SynthTimelineBuilder.stepDuration(bpm: bpm)

        struct Scheduled {
            let time: Double
            let chord: Int?
            let char: SynthTypedChar?
        }

        var scheduled: [Scheduled] = []
        var duration = 0.6
        var lastEnd = 0.0

        for event in timeline.events {
            if let chord = event.chord {
                let time = SynthTimelineBuilder.swingStep(event.at) * stepDuration
                scheduled.append(Scheduled(time: time, chord: chord, char: nil))
                duration = max(duration, time + 4.1)
                lastEnd = max(lastEnd, time + 4.1)
            } else if let char = event.char, !char.isSpaceOrNewline {
                let time = SynthTimelineBuilder.swingStep(event.at) * stepDuration
                scheduled.append(Scheduled(time: time, chord: nil, char: char))
                let eventLength: Double
                if char.isNote {
                    eventLength = 2.5
                } else if char.isPercussion {
                    eventLength = 0.75
                } else {
                    eventLength = 0.4
                }
                duration = max(duration, time + eventLength)
                lastEnd = max(lastEnd, time + eventLength)
            }
        }

        let maxDuration = 180.0
        duration = min(maxDuration, max(0.4, min(duration, lastEnd + 0.25)))
        let count = Int(duration * sampleRate)
        guard count > 0 else { return [] }

        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)

        func mixMono(_ mono: [Float], at time: Double, pan: Float) {
            let start = max(0, Int((time * sampleRate).rounded()))
            guard start < count else { return }
            let angle = (Double(pan) + 1) * Double.pi / 4
            let gl = Float(cos(angle))
            let gr = Float(sin(angle))
            let usable = min(mono.count, count - start)
            for i in 0..<usable {
                let value = SynthDSP.softClip(mono[i])
                left[start + i] += value * gl
                right[start + i] += value * gr
            }
        }

        for item in scheduled {
            if let chord = item.chord {
                mixMono(SynthDSP.chord(index: chord, sampleRate: sampleRate), at: item.time, pan: 0)
            } else if let char = item.char {
                if let noteIndex = char.noteIndex {
                    let pan = Float((Double(noteIndex) / 15.0 - 0.5) * 0.7)
                    mixMono(SynthDSP.voice(voice: char.voice, noteIndex: noteIndex, sampleRate: sampleRate), at: item.time, pan: pan)
                } else if let drumKind = char.drumKind {
                    mixMono(SynthDSP.drum(kind: drumKind, velocity: 1.0, sampleRate: sampleRate), at: item.time, pan: 0)
                }
            }
        }

        applyToneAndEcho(left: &left, right: &right, knobs: knobs, bpm: bpm, sampleRate: sampleRate)
        applyReverb(left: &left, right: &right, amount: knobs.indices.contains(2) ? knobs[2] : 0.35, sampleRate: sampleRate)

        // Final soft shoulder plus interleave.
        var stereo = [Float](repeating: 0, count: count * 2)
        for i in 0..<count {
            stereo[i * 2] = SynthDSP.softClip(left[i])
            stereo[i * 2 + 1] = SynthDSP.softClip(right[i])
        }
        return stereo
    }

    // MARK: - Effects for the saved file

    private static func applyToneAndEcho(
        left: inout [Float], right: inout [Float], knobs: [Float], bpm: Double, sampleRate: Double
    ) {
        let tone = Double(knobs.indices.contains(0) ? knobs[0] : 0.62)
        let echo = Double(knobs.indices.contains(1) ? knobs[1] : 0.30)
        let cutoff = min(260.0 * pow(2.0, tone * 6.1), sampleRate * 0.44)
        let q = 0.8 + (1.0 - tone) * 3.5

        // TPT state-variable lowpass, one per channel.
        var c1 = 0.0, c2 = 0.0, r1 = 0.0, r2 = 0.0
        let g = tan(Double.pi * cutoff / sampleRate)
        let k = 1.0 / q
        let a1 = 1.0 / (1.0 + g * (g + k))
        let a2 = g * a1
        let a3 = g * a2

        for i in 0..<left.count {
            let vL = (Double(left[i]) - c2)
            let v1L = a1 * c1 + a2 * vL
            let v2L = c2 + a2 * c1 + a3 * vL
            c1 = 2 * v1L - c1; c2 = 2 * v2L - c2
            let vR = (Double(right[i]) - r2)
            let v1R = a1 * r1 + a2 * vR
            let v2R = r2 + a2 * r1 + a3 * vR
            r1 = 2 * v1R - r1; r2 = 2 * v2R - r2
            left[i] = Float(v2L)
            right[i] = Float(v2R)
        }

        guard echo > 0.001 else { return }
        let delaySamples = max(1, Int((60.0 / bpm) * 0.75 * sampleRate))
        let feedback = Float(min(0.86, echo * 0.68))
        let wet = Float(min(0.85, echo * 0.75))
        var dl = [Float](repeating: 0, count: delaySamples)
        var dr = [Float](repeating: 0, count: delaySamples)
        var index = 0
        for i in 0..<left.count {
            let delayedL = dl[index]
            let delayedR = dr[index]
            // The echo send passes through a bandpass around 1300 Hz in the web version.
            // A gentle one-pole smoothing gives the same dark repeats.
            dl[index] = left[i] + delayedL * feedback
            dr[index] = right[i] + delayedR * feedback
            left[i] += delayedL * wet
            right[i] += delayedR * wet
            index += 1
            if index == delaySamples { index = 0 }
        }
    }

    private static func applyReverb(left: inout [Float], right: inout [Float], amount: Float, sampleRate: Double) {
        let wet = max(0, min(1, amount)) * 0.62
        guard wet > 0.002 else { return }
        let scale = sampleRate / 44_100.0

        struct Comb {
            var buffer: [Float]
            var index = 0
            var filterStore: Float = 0
            let feedback: Float = 0.80
            let damp: Float = 0.24

            init(length: Int) { buffer = [Float](repeating: 0, count: max(1, length)) }

            mutating func process(_ input: Float) -> Float {
                let output = buffer[index]
                filterStore = output * (1 - damp) + filterStore * damp
                buffer[index] = input + filterStore * feedback
                index += 1
                if index == buffer.count { index = 0 }
                return output
            }
        }

        struct Allpass {
            var buffer: [Float]
            var index = 0
            let feedback: Float = 0.5
            init(length: Int) { buffer = [Float](repeating: 0, count: max(1, length)) }
            mutating func process(_ input: Float) -> Float {
                let delayed = buffer[index]
                let output = -input + delayed
                buffer[index] = input + delayed * feedback
                index += 1
                if index == buffer.count { index = 0 }
                return output
            }
        }

        let combLengths = [1116, 1188, 1277, 1356, 1422, 1491]
        let allpassLengths = [556, 441, 341]
        var combL = combLengths.map { Comb(length: Int(Double($0) * scale)) }
        var combR = combLengths.map { Comb(length: Int(Double($0 + 23) * scale)) }
        var apL = allpassLengths.map { Allpass(length: Int(Double($0) * scale)) }
        var apR = allpassLengths.map { Allpass(length: Int(Double($0 + 23) * scale)) }

        for i in 0..<left.count {
            let inputL = (left[i] * 0.35) * wet
            let inputR = (right[i] * 0.35) * wet
            var accL: Float = 0
            var accR: Float = 0
            for c in combL.indices {
                accL += combL[c].process(inputL)
                accR += combR[c].process(inputR)
            }
            accL /= Float(combL.count)
            accR /= Float(combR.count)
            for a in apL.indices {
                accL = apL[a].process(accL)
                accR = apR[a].process(accR)
            }
            left[i] += accL
            right[i] += accR
        }
    }
}
