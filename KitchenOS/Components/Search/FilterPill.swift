//
//  FilterPill.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/7/26.
//
import SwiftUI

struct FilterPill: View {
    let title: String
    let icon: String
    let isSystemImage: Bool
    let onRemove: () -> Void
    
    var body: some View {
        HStack(spacing: 4) {
            if isSystemImage {
                Image(systemName: icon)
            } else {
                Image(icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
            }
            Text(title)
            
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.heavy))
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Remove \(title)")
        }
        .font(.block(.subheadline, .bold))
        .padding(.leading, 14)
        .foregroundStyle(Theme.ink)
        .background(Theme.card, in: Capsule())
    }
}
