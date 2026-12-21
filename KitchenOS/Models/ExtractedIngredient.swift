//
//  ExtractedIngredient.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/7/26.
//
nonisolated struct ExtractedIngredient: Codable, Sendable {
    let name: String?
    let amount: Double?
    let unit: String?
}
