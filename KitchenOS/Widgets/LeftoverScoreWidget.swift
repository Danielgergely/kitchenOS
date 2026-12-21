//
//  LeftoverScoreWidget.swift
//  KitchenOS
//
//  Share of this week's bought perishables the plan uses, and the first leftover.
//

import SwiftUI

struct LeftoverScoreWidget: View {
    let report: LeftoverReport
    let size: WidgetSize

    private var score: Int? { report.result.score }

    var body: some View {
        BaseWidgetLayout(
            size: size,
            color: .teal,
            icon: "takeoutbag.and.cup.and.straw.fill",
            title: "Leftover Score",
            subtitle: subtitle
        ) {
            ZStack {
                Circle().stroke(Color.teal.opacity(0.15), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: CGFloat(score ?? 0) / 100)
                    .stroke(Color.teal, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(3)
            .accessibilityHidden(true)
        } extraStats: {
            Text(score.map { "\($0)" } ?? "–")
                .font(.system(size == .large ? .largeTitle : .title, design: .rounded, weight: .bold))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .accessibilityLabel(score.map { "Leftover score \($0) of 100" } ?? "No perishables to buy")
        }
    }

    private var subtitle: String {
        if let first = report.leftovers.first { return LeftoverText.line(first) }
        return score == nil ? "Nothing perishable to buy" : "Nothing left over"
    }
}
