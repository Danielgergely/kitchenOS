//
//  Blocks.swift
//  KitchenOS
//
//  Shared pieces of the "Colour Blocks" look: plates, buttons, chips and stat blocks.
//

import SwiftUI
import SwiftData
import ImageIO

/// Downsampled, cached photos. The week shows up to 28 at once; decoding originals on every render stutters.
enum PhotoCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 80 * 1024 * 1024
        return cache
    }()

    static func image(_ data: Data?, points: CGFloat) -> UIImage? {
        guard let data, !data.isEmpty else { return nil }
        let pixels = Int(points * 3)
        // Data's own hash only reads the first bytes, which JPEG headers share.
        var hasher = Hasher()
        hasher.combine(data.count)
        hasher.combine(data.prefix(64))
        hasher.combine(data.suffix(256))
        hasher.combine(data.dropFirst(data.count / 2).prefix(256))
        let key = "\(hasher.finalize())-\(pixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: thumb)
        cache.setObject(image, forKey: key, cost: thumb.bytesPerRow * thumb.height)
        return image
    }
}

/// What a plate shows when there's no photo.
enum PlateSymbol: Equatable {
    case food(FoodType)
    case system(String)
}

/// A round photo, or the dish type's icon on a pale plate.
struct Plate: View {
    var imageData: Data?
    var symbol: PlateSymbol = .system("fork.knife")
    let size: CGFloat
    var dimmed = false

    var body: some View {
        ZStack {
            if let image = PhotoCache.image(imageData, points: size * 1.4) {
                Image(uiImage: image).resizable().scaledToFill().opacity(dimmed ? 0.55 : 1)
            } else {
                Color.white.opacity(0.42)
                Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: max(2, size * 0.035)).padding(size * 0.09)
                icon
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var icon: some View {
        switch symbol {
        case .food(let type):
            Image(type.info.icon).renderingMode(.template).resizable().scaledToFit()
                .frame(width: size * 0.4, height: size * 0.4)
        case .system(let name):
            Image(systemName: name).font(.system(size: size * 0.32, weight: .bold))
        }
    }
}

// MARK: - Buttons

struct BlockButtonStyle: ButtonStyle {
    var fill: Color = Theme.ink
    var ink: Color = Theme.ground
    var fullWidth = true
    var height: CGFloat = 56
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.block(.headline))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(ink)
            .padding(.horizontal, 22)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.spring(duration: 0.25, bounce: 0), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == BlockButtonStyle {
    /// The one main action of a screen.
    static var block: BlockButtonStyle { BlockButtonStyle() }
    static var blockCompact: BlockButtonStyle { BlockButtonStyle(fullWidth: false, height: 44) }
    static var blockSecondary: BlockButtonStyle { BlockButtonStyle(fill: Theme.raised, ink: Theme.ink, height: 50) }
}

/// Cards that are themselves buttons: a small press-in, no colour change.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.8 : 1)
            .animation(.spring(duration: 0.25, bounce: 0), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

// MARK: - Chips

/// A row of capsules to switch between a few views of the same screen.
struct ChipPicker<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.value) { option in
                    let isOn = option.value == selection
                    Button {
                        withAnimation(.snappy) { selection = option.value }
                    } label: {
                        Text(option.title)
                            .font(.block(.subheadline))
                            .foregroundStyle(isOn ? Theme.ground : Theme.ink)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .background(isOn ? Theme.ink : Theme.card, in: Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        // Else the chips run under the folded Duo's side bar.
        .clipped()
    }
}

/// A number with a word under it ("8 to buy").
struct StatBlock: View {
    let value: String
    let label: String
    var style: BlockStyle = .card
    var action: (() -> Void)?

    var body: some View {
        Button { action?() } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.block(.title, .black)).lineLimit(1).minimumScaleFactor(0.6)
                Text(label).font(.block(.subheadline, .bold))
            }
            .foregroundStyle(style.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(style.fill, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.pressable)
        .disabled(action == nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(action == nil ? [] : .isButton)
    }
}

/// Progress in one bar, for the shopping list and cook mode.
struct BlockProgress: View {
    let value: Double
    var track: Color = .white.opacity(0.6)
    var fill: Color = Theme.onBright

    var body: some View {
        Capsule().fill(track).frame(height: 12)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule().fill(fill).frame(width: value > 0 ? max(12, geo.size.width * min(1, value)) : 0)
                }
            }
            .animation(.snappy, value: value)
            .accessibilityHidden(true)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.block(.title3, .heavy)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Forms and lists

struct ThemedForm<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form { Group(content: content).listRowBackground(Theme.card) }.themedForm()
    }
}

struct ThemedList<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        List { Group(content: content).listRowBackground(Theme.card) }.themedForm()
    }
}

/// A recipe or meal in a list: small plate on its colour, title, detail.
struct DishRow: View {
    let recipe: Recipe
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(recipe.block.fill)
                Plate(imageData: recipe.image, symbol: .food(recipe.type), size: 44).foregroundStyle(recipe.block.ink)
            }
            .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 1) {
                Text(recipe.title).font(.block(.body, .bold)).foregroundStyle(Theme.ink)
                Text(detail).font(.block(.footnote, .semibold)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
