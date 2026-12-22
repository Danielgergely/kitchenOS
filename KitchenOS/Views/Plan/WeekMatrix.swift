//
//  WeekMatrix.swift
//  KitchenOS
//
//  The whole week at once: rows of plates (phone, Duo) or seven columns of blocks (iPad).
//

import SwiftUI

struct WeekCell {
    let title: String
    var imageData: Data?
    var symbol: PlateSymbol = .system("fork.knife")
    var isCooked = false
    var isLeftover = false
}

struct WeekMatrix: View {
    enum Style { case rows, columns }

    let dates: [Date]
    let style: Style
    /// The day shown next to the week; nil on phones, where a day opens its own page.
    var selected: Date?
    var rowHeight: CGFloat = 76
    let cell: (Date, MealType) -> WeekCell?
    let onSelectDay: (Date) -> Void
    let onTapCell: (Date, MealType) -> Void

    private static let main: [MealType] = [.breakfast, .lunch, .dinner]

    var body: some View {
        switch style {
        case .rows: rows
        case .columns: columns
        }
    }

    private func isSelected(_ date: Date) -> Bool {
        selected.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
    }

    private func dayLabel(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide)) + (Calendar.current.isDateInToday(date) ? ", today" : "")
    }

    // MARK: Rows

    private var rows: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 62, height: 1)
                ForEach(Self.main, id: \.self) { type in
                    Text(type.rawValue).font(.block(.caption, .bold)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
                }
                Color.clear.frame(width: selected == nil ? 24 : 0, height: 1)
            }
            .padding(.horizontal, 10)
            .accessibilityHidden(true)
            ForEach(dates, id: \.self) { row($0) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func row(_ date: Date) -> some View {
        let today = Calendar.current.isDateInToday(date)
        return HStack(spacing: 0) {
            Button { onSelectDay(date) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.block(.subheadline, .bold)).foregroundStyle(Theme.muted)
                    HStack(spacing: 5) {
                        Text(date.formatted(.dateTime.day())).font(.block(.title2, .black)).foregroundStyle(Theme.ink)
                        // The snack has no column of its own; its dot says one is planned.
                        if cell(date, .snack) != nil { Circle().fill(Theme.orange).frame(width: 9, height: 9) }
                    }
                }
                .frame(width: 62, alignment: .leading)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(dayLabel(date))
            .accessibilityValue(cell(date, .snack).map { "Snack: \($0.title)" } ?? "")
            .accessibilityAddTraits(isSelected(date) ? .isSelected : [])

            ForEach(Self.main, id: \.self) { type in
                circle(date, type).frame(maxWidth: .infinity)
            }
            if selected == nil {
                Image(systemName: "chevron.right").font(.footnote.weight(.heavy)).foregroundStyle(Theme.outline)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: rowHeight)
        .background {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            if today { shape.fill(Theme.card) }
            if isSelected(date) { shape.strokeBorder(Theme.ink, lineWidth: 2.5) }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelectDay(date) }
    }

    private func circle(_ date: Date, _ type: MealType) -> some View {
        let size = rowHeight - 14
        let meal = cell(date, type)
        return Button { onTapCell(date, type) } label: {
            ZStack {
                if let meal {
                    let fill = type.block.fill
                    Circle().fill(fill)
                    Plate(imageData: meal.imageData, symbol: meal.symbol, size: size - 8, dimmed: meal.isLeftover)
                        .foregroundStyle(type.block.ink)
                } else {
                    Circle().strokeBorder(Theme.outline, style: StrokeStyle(lineWidth: 2, dash: [5, 5])).padding(2)
                    Image(systemName: "plus").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.outline)
                }
            }
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) { if meal?.isCooked == true { cookedMark } }
            .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(cellLabel(date, type, meal))
    }

    private var cookedMark: some View {
        Image(systemName: "checkmark")
            .font(.caption2.weight(.black))
            .foregroundStyle(Theme.ground)
            .frame(width: 20, height: 20)
            .background(Theme.ink, in: Circle())
    }

    private func cellLabel(_ date: Date, _ type: MealType, _ meal: WeekCell?) -> String {
        let day = date.formatted(.dateTime.weekday(.wide))
        guard let meal else { return "Add \(type.rawValue), \(day)" }
        return "\(day) \(type.rawValue): \(meal.title)" + (meal.isCooked ? ", cooked" : "")
    }

    // MARK: Columns

    private var columns: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(dates, id: \.self) { date in
                VStack(spacing: 8) {
                    columnHeader(date)
                    ForEach(MealType.allCases, id: \.self) { type in
                        block(date, type).frame(height: type == .snack ? 76 : 142)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func columnHeader(_ date: Date) -> some View {
        let on = isSelected(date)
        return Button { onSelectDay(date) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.block(.subheadline, .bold)).opacity(0.75)
                Text(date.formatted(.dateTime.day())).font(.block(.title3, .black))
            }
            .foregroundStyle(on ? Theme.ground : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(on ? Theme.ink : (Calendar.current.isDateInToday(date) ? Theme.card : .clear), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(dayLabel(date))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func block(_ date: Date, _ type: MealType) -> some View {
        let meal = cell(date, type)
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button { onTapCell(date, type) } label: {
            Group {
                if let meal {
                    Text(meal.title)
                        .font(.block(.footnote, .heavy))
                        .multilineTextAlignment(.leading)
                        .lineLimit(type == .snack ? 2 : 3)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(type.block.ink)
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(alignment: .bottomTrailing) {
                            if type != .snack {
                                Plate(imageData: meal.imageData, symbol: meal.symbol, size: 92, dimmed: meal.isLeftover)
                                    .foregroundStyle(type.block.ink)
                                    .offset(x: 20, y: 22)
                            }
                        }
                        .background(type.block.fill)
                        .overlay(alignment: .bottomLeading) { if meal.isCooked { cookedMark.padding(10) } }
                } else {
                    shape.strokeBorder(Theme.outline.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                        .overlay { Image(systemName: "plus").font(.headline.weight(.heavy)).foregroundStyle(Theme.outline) }
                }
            }
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(cellLabel(date, type, meal))
    }
}
