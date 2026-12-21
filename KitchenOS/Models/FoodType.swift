//
//  FoodType.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//
// FoodType.swift
import Foundation

enum FoodType: String, Codable, CaseIterable {
    case starter = "Starter"
    case soup = "Soup"
    case salad = "Salad"
    case mainDish = "Main Dish"
    case desert = "Desert"
    case snack = "Snack"
    case side = "Side"
    case other = "Other"

    struct Info {
        let name: String
        let icon: String
    }

    var info: Info {
        switch self {
        case .starter:   return .init(name: rawValue, icon: "cheese")
        case .soup:      return .init(name: rawValue, icon: "noodles")
        case .salad:     return .init(name: rawValue, icon: "vegetable.lettuce")
        case .mainDish:  return .init(name: rawValue, icon: "main.dish")
        case .desert:    return .init(name: rawValue, icon: "birthday.cake")
        case .snack:     return .init(name: rawValue, icon: "cookies")
        case .side:      return .init(name: rawValue, icon: "french.fries")
        case .other:     return .init(name: rawValue, icon: "paella")
        }
    }
}

import SwiftUI

extension FoodType {
    /// Placeholder tint for recipes without a photo.
    var tint: Color {
        switch self {
        case .starter: return .orange
        case .soup: return .red
        case .salad: return .mint
        case .mainDish: return .green
        case .desert: return .pink
        case .snack: return .yellow
        case .side: return .brown
        case .other: return .indigo
        }
    }
}

/// Soft tinted stand-in for a missing recipe photo.
struct RecipePlaceholder: View {
    let type: FoodType
    var iconSize: CGFloat = 44

    var body: some View {
        ZStack {
            LinearGradient(colors: [type.tint.opacity(0.32), type.tint.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(type.info.icon)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(type.tint.opacity(0.85))
                .padding(.bottom, iconSize * 0.5)
        }
        .accessibilityHidden(true)
    }
}
