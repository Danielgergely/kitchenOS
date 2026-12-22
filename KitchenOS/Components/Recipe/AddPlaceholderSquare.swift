//
//  AddPlaceholderSquare.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/28/26.
//
import SwiftUI

struct AddPlaceholderSquare: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Color.clear
                .aspectRatio(0.94, contentMode: .fit)
                .overlay {
                    VStack(spacing: 10) {
                        Image(systemName: "plus").font(.title.weight(.heavy))
                        Text(title).font(.block(.subheadline, .bold)).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(Theme.muted)
                }
                .background {
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .strokeBorder(Theme.outline, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }
}
