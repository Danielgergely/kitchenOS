//
//  Tag.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
import SwiftUI
import SwiftData

enum TagColor: String, Codable, CaseIterable {
    case red, orange, yellow, green, blue, purple, pink, indigo
    
    var style: BlockStyle {
        switch self {
        case .red: BlockStyle(fill: Color(hex: 0xF08A86), ink: Theme.onBright)
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .aubergine
        case .pink: .pink
        case .indigo: BlockStyle(fill: Color(hex: 0x3B55A5), ink: .white)
        }
    }

    var displayColor: Color { style.fill }
}

@Model
final class Tag {
    var id: UUID = UUID()
    var name: String = ""
    var color: TagColor = TagColor.blue
    var icon: String = ""
    
    var recipes: [Recipe]?
    var ingredients: [Ingredient]?
    
    init(id: UUID = UUID(), name: String, icon: String, color: TagColor = .blue) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
    }
}
