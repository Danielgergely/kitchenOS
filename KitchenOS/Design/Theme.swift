//
//  Theme.swift
//  KitchenOS
//
//  "Colour Blocks": one colour per meal, round plates, heavy rounded type.
//

import SwiftUI

enum Theme {
    // Surfaces
    static let ground = Color(light: 0xEAF2EC, dark: 0x0E1A13)
    static let card = Color(light: 0xFFFFFF, dark: 0x1D2F24)
    static let raised = Color(light: 0xEAF2EC, dark: 0x2A4033)

    // Text on surfaces
    static let ink = Color(light: 0x14301F, dark: 0xEAF2EC)
    static let muted = Color(light: 0x45604F, dark: 0xA9BFB1)
    static let warning = Color(light: 0xA83A12, dark: 0xFF9D76)
    static let outline = Color(light: 0x8CA596, dark: 0x5F7869)

    // Blocks: the same in light and dark, always with `onBright` text (except aubergine).
    static let yellow = Color(hex: 0xFFC93C)
    static let green = Color(hex: 0x8FD07A)
    static let orange = Color(hex: 0xFF9D76)
    static let pink = Color(hex: 0xF6B8D0)
    static let blue = Color(hex: 0x9CCBEF)
    static let aubergine = Color(light: 0x4A2A80, dark: 0x5C3A9C)
    static let onBright = Color(hex: 0x14301F)

    /// Tint for controls: dark green, light green in dark mode.
    static let accent = Color(light: 0x14301F, dark: 0x8FD07A)

    static let blockRadius: CGFloat = 28

    /// Large titles in the app's rounded face; everything else about the bars stays native.
    static func applyNavigationFonts() {
        func rounded(_ style: UIFont.TextStyle, _ weight: UIFont.Weight, size: CGFloat? = nil) -> UIFont {
            let base = UIFont.systemFont(ofSize: size ?? UIFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
            let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 0) } ?? base
            return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
        }
        let bar = UINavigationBar.appearance()
        let ink = UIColor(ink)
        bar.largeTitleTextAttributes = [.font: rounded(.largeTitle, .black, size: 34), .foregroundColor: ink]
        bar.titleTextAttributes = [.font: rounded(.headline, .bold, size: 17), .foregroundColor: ink]
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) })
    }
}

/// A block's fill with the text colour that stays readable on it.
struct BlockStyle: Equatable {
    let fill: Color
    let ink: Color

    static let yellow = BlockStyle(fill: Theme.yellow, ink: Theme.onBright)
    static let green = BlockStyle(fill: Theme.green, ink: Theme.onBright)
    static let orange = BlockStyle(fill: Theme.orange, ink: Theme.onBright)
    static let pink = BlockStyle(fill: Theme.pink, ink: Theme.onBright)
    static let blue = BlockStyle(fill: Theme.blue, ink: Theme.onBright)
    static let aubergine = BlockStyle(fill: Theme.aubergine, ink: .white)
    static let card = BlockStyle(fill: Theme.card, ink: Theme.ink)
}

extension MealType {
    var block: BlockStyle {
        switch self {
        case .breakfast: .yellow
        case .lunch: .green
        case .dinner: .aubergine
        case .snack: .orange
        }
    }
}

extension Recipe {
    var block: BlockStyle { .recipe(title: title, type: type) }
}

extension BlockStyle {
    /// `hashValue` changes every launch, so colours need their own hash.
    static func stableIndex(_ text: String, _ count: Int) -> Int {
        Int(text.unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1.value) } % UInt64(count))
    }

    /// Main dishes rotate through three colours (stable per title), so a library full of them isn't one wall of orange.
    static func recipe(title: String, type: FoodType) -> BlockStyle {
        switch type {
        case .salad: return .green
        case .desert: return .pink
        case .side: return .blue
        case .snack, .starter: return .yellow
        case .soup: return .aubergine
        case .mainDish, .other:
            return [.orange, .yellow, .aubergine][stableIndex(title, 3)]
        }
    }
}

extension Font {
    static func block(_ style: Font.TextStyle, _ weight: Font.Weight = .heavy) -> Font {
        .system(style, design: .rounded, weight: weight)
    }
}

extension View {
    /// Page background used behind every screen.
    func themedGround() -> some View {
        background(Theme.ground.ignoresSafeArea())
    }

    /// Forms and lists: the app's ground instead of system grey.
    func themedForm() -> some View {
        scrollContentBackground(.hidden).themedGround().fontDesign(.rounded)
    }

    func cardBlock(padding: CGFloat = 18, radius: CGFloat = Theme.blockRadius) -> some View {
        self.padding(padding).background(Theme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Everything a presented sheet or the app root needs to look the part.
    func themedRoot() -> some View {
        fontDesign(.rounded).tint(Theme.accent)
    }
}
