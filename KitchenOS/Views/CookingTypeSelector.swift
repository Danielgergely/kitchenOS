//
//  CookingTypeSelector.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/8/26.
//
import SwiftUI

struct CookingTypeSelector: View {
    @Binding var selection: CookingType
    
    var body: some View {
        HStack(spacing: 8) {
            ForEach(CookingType.allCases, id: \.self) { type in
                Button {
                    withAnimation(.snappy) {
                        selection = type
                    }
                } label: {
                    Text(type.rawValue.replacingOccurrences(of: " Meal", with: ""))
                        .font(.block(.footnote, .bold))
                        .minimumScaleFactor(0.8)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .background(selection == type ? Theme.ink : Theme.card)
                        .foregroundStyle(selection == type ? Theme.ground : Theme.ink)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
