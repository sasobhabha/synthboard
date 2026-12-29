import UIKit

enum BoardKeyKind: Equatable {
    case screen
    case knob
    case disc
    case black
    case speaker
}

enum BoardKeyAction: Equatable {
    case none
    case letter
    case shift
    case delete
    case returnKey
    case space
    case mode
    case beat
    case record
    case play
    case stop
    case voice(Int)
}

enum KeyIcon: Equatable {
    case record
    case play
    case stop
    case delete
    case returnArrow
    case beat
    case voiceBar
}

enum GlyphSize: Equatable {
    case regular
    case small
    case label
}

struct KeyCap: Equatable {
    var character: String? = nil
    var shifted: String? = nil
    var mark: String? = nil
    var markSize: GlyphSize = .regular
    var icon: KeyIcon? = nil
    /// Used by the record key so its dot can be drawn in the hot colour.
    var hotIcon: Bool = false
}

struct BoardKey: Equatable {
    let id: Int
    let x: CGFloat
    let y: CGFloat
    let w: CGFloat
    let h: CGFloat
    let kind: BoardKeyKind
    let action: BoardKeyAction
    let caps: [KeyCap]
    let straightHalf: CGFloat
    let knobIndex: Int?

    var isTappable: Bool {
        kind != .screen && kind != .speaker
    }
}

enum KeyboardLayout {
    // Base board coordinates (402 x 330).
    static let boardWidth: CGFloat = 402
    static let boardHeight: CGFloat = 330
    static let fieldOrigin = CGPoint(x: 13.0, y: 18.5)
    static let unit: CGFloat = 37.6
    static let fieldSize = CGSize(width: 10 * unit, height: 6.5 * unit)
    static let caseRect = CGRect(x: 5.5, y: 11.0, width: 391.0, height: 259.4)
    static let trayCornerRadius: CGFloat = 26
    static let tileInset: CGFloat = 0.042 * unit
    static let globeHitRect = CGRect(x: 20, y: 276, width: 62, height: 48)
    static let soundHitRect = CGRect(x: 320, y: 276, width: 62, height: 48)

    static let voiceNames = ["KEYS", "WAVES", "PLUCK", "BIRDS"]

    static let knobNames = ["TONE", "ECHO", "SPACE", "TEMPO"]
    static let defaultKnobs: [Float] = [0.62, 0.30, 0.35, 0.50]

    static let screenKeyID = 0
    static let knobKeyIDs = [1, 2, 3, 4]
    static let speakerKeyID = 12

    static let keys: [BoardKey] = makeKeys()

    static func key(id: Int) -> BoardKey? {
        guard id >= 0, id < keys.count else { return nil }
        return keys[id]
    }

    static func keyCenter(_ key: BoardKey) -> CGPoint {
        CGPoint(
            x: fieldOrigin.x + (key.x + key.w / 2) * unit,
            y: fieldOrigin.y + (key.y + key.h / 2) * unit
        )
    }

    /// Frame of the white tile that sits in the black well.
    static func tileRect(for key: BoardKey) -> CGRect {
        let cell = CGRect(
            x: fieldOrigin.x + key.x * unit,
            y: fieldOrigin.y + key.y * unit,
            width: key.w * unit,
            height: key.h * unit
        )
        return cell.insetBy(dx: tileInset, dy: tileInset)
    }

    /// Frame of the raised cap (or the screen glass) inside the tile.
    static func capRect(for key: BoardKey) -> CGRect {
        let tile = tileRect(for: key)
        if key.kind == .knob || key.kind == .screen || key.kind == .speaker {
            return tile
        }
        let capWidth = (2 * (key.straightHalf + 0.33)) * unit
        let capHeight = 0.66 * unit
        return CGRect(
            x: tile.midX - capWidth / 2,
            y: tile.midY - capHeight / 2,
            width: capWidth,
            height: capHeight
        )
    }

    static func basePoint(from point: CGPoint, in bounds: CGSize) -> CGPoint {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        return CGPoint(
            x: point.x / bounds.width * boardWidth,
            y: point.y / bounds.height * boardHeight
        )
    }

    static func key(at basePoint: CGPoint) -> BoardKey? {
        for key in keys where key.isTappable {
            let cell = CGRect(
                x: fieldOrigin.x + key.x * unit,
                y: fieldOrigin.y + key.y * unit,
                width: key.w * unit,
                height: key.h * unit
            )
            if cell.contains(basePoint) { return key }
        }
        return nil
    }

    /// Returns the typed text, note index, and drum kind for a key press.
    static func typedOutput(for key: BoardKey, layer: Int, shiftOn: Bool) -> (text: String, noteIndex: Int?, drumKind: Int?)? {
        guard key.action == .letter else { return nil }
        let cap = key.caps[min(layer, key.caps.count - 1)]
        let text: String?
        if layer == 0, shiftOn, let upper = cap.shifted {
            text = upper
        } else {
            text = cap.character
        }
        guard let text else { return nil }
        return (text, noteIndex(for: text, on: key, layer: layer), drumKind(for: text))
    }

    static func noteIndex(for text: String, on key: BoardKey, layer: Int) -> Int? {
        if layer == 1 {
            // Numbers live on the QWERTY row; every other sign is percussion.
            if let digitIndex = "1234567890".firstIndex(of: Character(text)) {
                let position = "1234567890".distance(from: "1234567890".startIndex, to: digitIndex)
                return 6 + position
            }
            return nil
        }
        let lower = text.lowercased()
        if let pos = "qwertyuiop".firstIndex(of: Character(lower)) {
            return 6 + "qwertyuiop".distance(from: "qwertyuiop".startIndex, to: pos)
        }
        if let pos = "asdfghjkl".firstIndex(of: Character(lower)) {
            return 3 + "asdfghjkl".distance(from: "asdfghjkl".startIndex, to: pos)
        }
        if let pos = "zxcvbnm".firstIndex(of: Character(lower)) {
            return "zxcvbnm".distance(from: "zxcvbnm".startIndex, to: pos)
        }
        return nil
    }

    static func drumKind(for text: String) -> Int? {
        switch text {
        case ".": return 1
        case ",": return 2
        case "?": return 5
        case "!": return 4
        case "-", "/": return 3
        case "#": return 0
        case "@": return 5
        case " ", "\n": return nil
        default:
            // Any other punctuation key makes a sound; letters and digits are notes.
            if text.count == 1, let scalar = text.unicodeScalars.first,
               !CharacterSet.alphanumerics.contains(scalar) {
                return 3
            }
            return nil
        }
    }

    static func noteIndex(forSequenceChar text: String) -> Int? {
        guard text.count == 1, let char = text.first else { return nil }
        if let pos = "1234567890".firstIndex(of: char) {
            return 6 + "1234567890".distance(from: "1234567890".startIndex, to: pos)
        }
        let lower = text.lowercased()
        if let pos = "qwertyuiop".firstIndex(of: Character(lower)) {
            return 6 + "qwertyuiop".distance(from: "qwertyuiop".startIndex, to: pos)
        }
        if let pos = "asdfghjkl".firstIndex(of: Character(lower)) {
            return 3 + "asdfghjkl".distance(from: "asdfghjkl".startIndex, to: pos)
        }
        if let pos = "zxcvbnm".firstIndex(of: Character(lower)) {
            return "zxcvbnm".distance(from: "zxcvbnm".startIndex, to: pos)
        }
        return nil
    }

    static func noteIndex(forSequenceChar text: String, layer: Int) -> Int? {
        guard layer == 1 else { return noteIndex(forSequenceChar: text) }
        if let pos = "1234567890".firstIndex(of: Character(text)) {
            return 6 + "1234567890".distance(from: "1234567890".startIndex, to: pos)
        }
        return nil
    }

    private static func makeKeys() -> [BoardKey] {
        var result: [BoardKey] = []

        func add(
            x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat,
            kind: BoardKeyKind, action: BoardKeyAction,
            caps: [KeyCap], straightHalf: CGFloat = 0, knobIndex: Int? = nil
        ) {
            let id = result.count
            result.append(BoardKey(
                id: id, x: x, y: y, w: w, h: h, kind: kind, action: action,
                caps: caps, straightHalf: straightHalf, knobIndex: knobIndex
            ))
        }

        let same = { (cap: KeyCap) -> [KeyCap] in [cap, cap] }

        // Row 0: screen and four knobs.
        add(x: 0, y: 0, w: 4, h: 1.5, kind: .screen, action: .none, caps: same(KeyCap()))
        for i in 0..<4 {
            add(
                x: 4 + CGFloat(i) * 1.5, y: 0, w: 1.5, h: 1.5,
                kind: .knob, action: .none, caps: same(KeyCap()), knobIndex: i
            )
        }

        // Row 1: transport, voices, speaker.
        add(x: 0, y: 1.5, w: 1, h: 1, kind: .disc, action: .record,
            caps: same(KeyCap(icon: .record, hotIcon: true)))
        add(x: 1, y: 1.5, w: 1, h: 1, kind: .disc, action: .play,
            caps: same(KeyCap(icon: .play)))
        add(x: 2, y: 1.5, w: 1, h: 1, kind: .disc, action: .stop,
            caps: same(KeyCap(icon: .stop)))
        for i in 0..<4 {
            let cap: KeyCap = i == 0
                ? KeyCap(icon: .voiceBar)
                : KeyCap(mark: "\(i + 1)")
            add(
                x: 3 + CGFloat(i), y: 1.5, w: 1, h: 1,
                kind: .disc, action: .voice(i), caps: same(cap)
            )
        }
        add(x: 7, y: 1.5, w: 3, h: 1, kind: .speaker, action: .none, caps: same(KeyCap()))

        // QWERTY row.
        let qwerty = Array("qwertyuiop")
        let digits = Array("1234567890")
        for i in 0..<10 {
            let lower = String(qwerty[i])
            let cap0 = KeyCap(character: lower, shifted: lower.uppercased())
            let cap1 = KeyCap(character: String(digits[i]))
            add(
                x: CGFloat(i), y: 2.5, w: 1, h: 1,
                kind: .disc, action: .letter, caps: [cap0, cap1]
            )
        }

        // Home row: black keys.
        let home = Array("asdfghjkl")
        let homeSigns = Array("-/:;()$&@")
        for i in 0..<9 {
            let key = home[i]
            let lower = String(key)
            let cap0 = KeyCap(character: lower, shifted: lower.uppercased())
            let cap1 = KeyCap(character: String(homeSigns[i]))
            let x: CGFloat = i == 0 ? 0 : CGFloat(i) + 0.5
            let w: CGFloat = i % 8 == 0 ? 1.5 : 1
            add(
                x: x, y: 3.5, w: w, h: 1,
                kind: .black, action: .letter, caps: [cap0, cap1]
            )
        }

        // Shift, ZXCVBNM, delete.
        add(x: 0, y: 4.5, w: 1.5, h: 1, kind: .disc, action: .shift,
            caps: same(KeyCap(mark: "shift", markSize: .small)), straightHalf: 0.25)
        let bottomLetters = Array("zxcvbnm")
        let bottomSigns = Array(".,?!'\"#")
        for i in 0..<7 {
            let lower = String(bottomLetters[i])
            let cap0 = KeyCap(character: lower, shifted: lower.uppercased())
            let cap1 = KeyCap(character: String(bottomSigns[i]))
            add(
                x: CGFloat(i) + 1.5, y: 4.5, w: 1, h: 1,
                kind: .disc, action: .letter, caps: [cap0, cap1]
            )
        }
        add(x: 8.5, y: 4.5, w: 1.5, h: 1, kind: .disc, action: .delete,
            caps: same(KeyCap(icon: .delete)), straightHalf: 0.25)

        // Bottom row: mode, beat, space, return.
        add(x: 0, y: 5.5, w: 1.5, h: 1, kind: .disc, action: .mode,
            caps: [
                KeyCap(mark: "123", markSize: .label),
                KeyCap(mark: "abc", markSize: .label)
            ], straightHalf: 0.25)
        add(x: 1.5, y: 5.5, w: 1, h: 1, kind: .disc, action: .beat,
            caps: same(KeyCap(icon: .beat)))
        add(x: 2.5, y: 5.5, w: 5, h: 1, kind: .disc, action: .space,
            caps: same(KeyCap()), straightHalf: 2.0)
        add(x: 7.5, y: 5.5, w: 2.5, h: 1, kind: .disc, action: .returnKey,
            caps: same(KeyCap(icon: .returnArrow)), straightHalf: 0.75)

        return result
    }
}

enum ShiftState {
    case off
    case once
    case locked

    var isActive: Bool { self != .off }
}
