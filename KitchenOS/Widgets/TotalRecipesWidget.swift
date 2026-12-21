//
//  TotalRecipesWidget.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/8/26.
//
import SwiftUI

struct TotalRecipesWidget: View {
    let recipeCount: Int
    let size: WidgetSize
    
    var body: some View {
        BaseWidgetLayout(
            size: size,
            color: .indigo,
            icon: "book.pages.fill",
            title: "Total Recipes",
            subtitle: recipeCount == 0 ? "Add your first recipe" : "In your library"
        ) {
            // Extra Stats
            Text("\(recipeCount)")
                .font(.system(size == .large ? .largeTitle : .title, design: .rounded, weight: .bold))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
        }
    }
}
