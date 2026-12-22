//
//  TagPil.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/1/26.
//
import SwiftUI
import SwiftData

struct TagPill: View {
    let tag: Tag
    var isSelected: Bool = true
    
    var body: some View {
        HStack(spacing: 4) {
            Image(tag.icon)
            Text(tag.name)
        }
        .font(.block(.caption, .bold))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .foregroundStyle(isSelected ? tag.color.style.ink : Theme.ink)
        .background(isSelected ? tag.color.style.fill : Theme.card, in: Capsule())
    }
}
