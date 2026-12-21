//
//  BaseWidgetLayout.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/8/26.
//
import SwiftUI

struct BaseWidgetLayout<MainContent: View, ExtraStats: View>: View {
    let size: WidgetSize
    let color: Color
    let icon: String
    let title: String
    let subtitle: String?
    
    @ViewBuilder let mainContent: () -> MainContent
    @ViewBuilder let extraStats: () -> ExtraStats
    /// Art only for data (ring, chart, photo); icon-only tiles repeated the header icon.
    var hasArt = true

    @ScaledMetric(relativeTo: .body) private var smallArt = 48
    @ScaledMetric(relativeTo: .body) private var mediumArt = 100
    @ScaledMetric(relativeTo: .body) private var largeArt = 140
    
    /// Hide the art slot (e.g. a recipe without a photo).
    func art(_ shown: Bool) -> Self {
        var copy = self
        copy.hasArt = hasArt && shown
        return copy
    }

    private var header: some View {
        Label(title, systemImage: icon)
            .font(.caption.bold())
            .foregroundStyle(color)
            .accessibilityAddTraits(.isHeader)
            .textCase(.uppercase)
            .lineLimit(1)
    }

    private var artSide: CGFloat { size == .small ? smallArt : (size == .large ? largeArt : mediumArt) }

    @ViewBuilder
    private func content(isSmall: Bool) -> some View {
        if isSmall {
            VStack(alignment: .leading, spacing: 8) {
                header
                if hasArt {
                    mainContent().frame(width: artSide, height: artSide)
                }
                Spacer(minLength: 0)
                extraStats()
                if let sub = subtitle {
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        } else {
            HStack(alignment: .top, spacing: 16) {
                if hasArt {
                    mainContent().frame(width: artSide, height: artSide)
                }
                VStack(alignment: .leading, spacing: 4) {
                    header
                    if !hasArt { Spacer(minLength: 0) }
                    extraStats()
                    if let sub = subtitle {
                        Spacer(minLength: 0)
                        Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    var body: some View {
        content(isSmall: size == .small)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Color.black.opacity(0.05), radius: 10, x: 0, y: 4)
        
        // Aspect ratios: Small = 1:1, Medium = 2.1:1, Large = 1:1
        //.aspectRatio(size == .medium ? 2.1 : 1.0, contentMode: .fit)
    }
}

extension BaseWidgetLayout where MainContent == EmptyView {
    init(size: WidgetSize, color: Color, icon: String, title: String, subtitle: String?,
         @ViewBuilder extraStats: @escaping () -> ExtraStats) {
        self.init(size: size, color: color, icon: icon, title: title, subtitle: subtitle,
                  mainContent: { EmptyView() }, extraStats: extraStats, hasArt: false)
    }
}
