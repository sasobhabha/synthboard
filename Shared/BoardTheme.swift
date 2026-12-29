import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    func mixed(with other: UIColor, amount: CGFloat) -> UIColor {
        let t = max(0, min(1, amount))
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: a1 + (a2 - a1) * t
        )
    }

    func lighter(_ amount: CGFloat) -> UIColor { mixed(with: .white, amount: amount) }
    func darker(_ amount: CGFloat) -> UIColor { mixed(with: .black, amount: amount) }
}

enum BoardAppearance: Int, CaseIterable {
    case day
    case night

    var title: String { self == .day ? "Day" : "Night" }
}

struct BoardPalette {
    let appearance: BoardAppearance

    let tray: UIColor
    let metalTop: UIColor
    let metalBottom: UIColor
    let metalEdge: UIColor
    let metalInnerEdge: UIColor
    let well: UIColor
    let tileFill: UIColor
    let tileEdge: UIColor

    let capTop: UIColor
    let capBottom: UIColor
    let capEdge: UIColor
    let capText: UIColor
    let capShadow: UIColor

    let blackTop: UIColor
    let blackBottom: UIColor
    let blackText: UIColor
    let blackShadow: UIColor

    let ink: UIColor
    let softInk: UIColor
    let hot: UIColor
    let iconInk: UIColor

    let knobRing: UIColor
    let knobDish: UIColor
    let knobColors: [UIColor]
    let knobHighlights: [UIColor]
    let knobShadows: [UIColor]

    let screenBackground: UIColor
    let screenInk: UIColor
    let screenDim: UIColor
    let screenBlue: UIColor
    let screenOchre: UIColor
    let screenGrey: UIColor
    let screenRed: UIColor

    static let day = BoardPalette(appearance: .day)
    static let night = BoardPalette(appearance: .night)

    static func palette(for appearance: BoardAppearance) -> BoardPalette {
        appearance == .day ? .day : .night
    }

    private init(appearance: BoardAppearance) {
        self.appearance = appearance
        let night = appearance == .night

        tray = UIColor(hex: night ? 0x242426 : 0xD2D5DA)
        metalTop = UIColor(hex: night ? 0x605E5B : 0xE7E8EA)
        metalBottom = UIColor(hex: night ? 0x2C2B29 : 0xBEC0C4)
        metalEdge = UIColor(hex: night ? 0x77746F : 0xF7F7F8)
        metalInnerEdge = UIColor(hex: night ? 0x1B1A19 : 0x9B9DA1)
        well = UIColor(hex: night ? 0x040405 : 0x08090A)
        tileFill = UIColor(hex: night ? 0x969492 : 0xEAE7E3)
        tileEdge = UIColor(hex: night ? 0xAAA8A5 : 0xF5F3F0)

        capTop = UIColor(hex: night ? 0xD6D3CE : 0xF4F2EF)
        capBottom = UIColor(hex: night ? 0xADAAA6 : 0xCECBC7)
        capEdge = UIColor(hex: night ? 0x888682 : 0xB4B1AC)
        capText = UIColor(hex: night ? 0x1B1B1D : 0x3D3C3A)
        capShadow = UIColor.black.withAlphaComponent(night ? 0.55 : 0.28)

        blackTop = UIColor(hex: night ? 0x2D2E31 : 0x2B2C2F)
        blackBottom = UIColor(hex: night ? 0x0D0E10 : 0x0C0D0F)
        blackText = UIColor(hex: night ? 0xF4F1EB : 0xECE9E3)
        blackShadow = UIColor.black.withAlphaComponent(0.5)

        ink = UIColor(hex: night ? 0xF4F4F5 : 0x111113)
        softInk = UIColor(hex: night ? 0x8C8C92 : 0x8A8A8F)
        hot = UIColor(hex: 0xFF5A24)
        iconInk = UIColor(hex: night ? 0xD6D6DA : 0x3A3C42)

        knobRing = UIColor(hex: night ? 0x77716C : 0x9D8878)
        knobDish = UIColor(hex: night ? 0x8A8886 : 0xE8E5E1)
        knobColors = [
            UIColor(hex: 0x222D5D),
            UIColor(hex: 0xB08451),
            UIColor(hex: 0x8C8F93),
            UIColor(hex: 0xF05020)
        ]
        knobHighlights = [
            UIColor(hex: 0x3B4B88),
            UIColor(hex: 0xD4A670),
            UIColor(hex: 0xB6B9BD),
            UIColor(hex: 0xFF7D50)
        ]
        knobShadows = [
            UIColor(hex: 0x10183A),
            UIColor(hex: 0x6F4E2B),
            UIColor(hex: 0x53565A),
            UIColor(hex: 0xB03109)
        ]

        screenBackground = UIColor(hex: 0x070708)
        screenInk = UIColor(hex: 0xEFECE4)
        screenDim = UIColor(hex: 0x8E8B84)
        screenBlue = UIColor(hex: 0x4AA0FF)
        screenOchre = UIColor(hex: 0xD99A48)
        screenGrey = UIColor(hex: 0x99A0A6)
        screenRed = UIColor(hex: 0xFF3A17)
    }

    var screenHUDColors: [UIColor] { [screenBlue, screenOchre, screenGrey, screenRed] }
}
