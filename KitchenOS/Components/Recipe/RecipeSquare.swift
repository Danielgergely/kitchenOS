//
//  RecipeSquare.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/28/26.
//
import SwiftData
import SwiftUI

struct RecipeSquare: View {
    let recipe: Recipe
    
    var onRemove: (() -> Void)? = nil
    
    @State private var showingRemoveConfirmation = false
    @State private var showingPlanner = false
    @State private var exportFile: ExportFile?
    
    var body: some View {
        Group {
            // If the recipe is deleted or detached from the database, hide it instantly.
            if recipe.isDeleted || recipe.modelContext == nil {
                EmptyView()
            } else {
                // ✅ YOUR EXISTING UI
                ZStack(alignment: .bottomLeading) {
                    // image background
                    if let data = recipe.image, let uiImage = UIImage(data: data) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                            .clipped()
                    } else {
                        RecipePlaceholder(type: recipe.type)
                    }
                    
                    // Infos background
                    LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                    
                    // Text block
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recipe.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                        
                        // Rating
                        if let rating = recipe.averageRating {
                            let stars = Int(rating.rounded())
                            HStack(spacing: 2) {
                                ForEach(0..<stars, id: \.self) { _ in
                                    Image(systemName: "star.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.yellow)
                                }
                            }
                            .padding(.bottom, 2)
                        }
                        
                        Label("\(recipe.prepTime.totalMinutes) min", systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.9))
                    }
                    .padding(12)
                }
                .overlay(alignment: .topTrailing) {
                    // inside a cook book
                    if onRemove != nil {
                        Button {
                            showingRemoveConfirmation = true
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.title2)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .red)
                                .shadow(radius: 2)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Remove from cookbook")
                        .buttonStyle(.plain)
                    } else if recipe.book != nil {
                        Image("cooking.book")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 18, height: 18)
                            .foregroundStyle(.white)
                            .padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                )
                .accessibilityElement(children: .combine)
                .contextMenu {
                    Button {
                        showingPlanner = true
                    } label: {
                        Label("Plan Meal...", systemImage: "calendar.badge.plus")
                    }
                    Button {
                        if let url = DataExchangeService.exportRecipe(recipe) {
                            exportFile = ExportFile(url: url)
                        }
                    } label: {
                        Label("Share Recipe...", systemImage: "square.and.arrow.up")
                    }
                }
                .sheet(isPresented: $showingPlanner) {
                    MealPlannerSheet(recipe: recipe)
                }
                .sheet(item: $exportFile) { file in
                    ShareSheet(activityItems: [file.url])
                }
                .confirmationDialog("Remove recipe from Cookbook?", isPresented: $showingRemoveConfirmation, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) {
                        onRemove?()
                    }
                    Button("Cancel", role: .cancel) { }
                } message:  {
                    let bookTitle = recipe.book?.title ?? "this cookbook"
                    let message = "This will remove recipe \(recipe.title) from \(bookTitle) but it will stay in your main library."
                    Text(message)
                }
            }
        }
    }
}
