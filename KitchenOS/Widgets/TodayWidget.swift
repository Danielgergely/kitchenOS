//
//  TodayWidget.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/8/26.
//
import SwiftUI

struct TodayWidget: View {
    let meals: [PlannedMeal]
    let isLandscape: Bool
    /// Phone width: one row per meal instead of side-by-side columns.
    var isCompact = false
    
    var body: some View {
        DashboardCard(color: .blue) {
            VStack(alignment: .leading, spacing: 16) {
                
                // --- Header ---
                HStack {
                    Label("Today's Plan", systemImage: "calendar.day.timeline.left")
                        .font(.title3.bold())
                        .foregroundStyle(.blue)
                    Spacer()
                    Text(Date().formatted(.dateTime.weekday().day()))
                        .font(.subheadline.bold())
                        .foregroundStyle(.secondary)
                }
                
                let todaysMeals = meals.filter { Calendar.current.isDateInToday($0.day?.date ?? .distantPast) }
                
                // --- Content ---
                if todaysMeals.isEmpty {
                    VStack(spacing: 12) {
                        Spacer(minLength: 0)
                        Image(systemName: "fork.knife.circle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Text("Nothing planned for today.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, isCompact ? 8 : 0)
                } else if isCompact {
                    VStack(spacing: 12) {
                        ForEach(todaysMeals.sorted(by: { Self.order($0.type) < Self.order($1.type) })) { meal in
                            compactRow(meal)
                        }
                    }
                } else {
                    let mealLayout = isLandscape ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                    
                    mealLayout {
                        ForEach(todaysMeals.sorted(by: { Self.order($0.type) < Self.order($1.type) })) { meal in
                            
                            // Individual Meal Item
                            VStack(alignment: .leading, spacing: 8) {
                                Text(meal.type.rawValue.capitalized)
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                                    .textCase(.uppercase)
                                
                                let leftoverImageData = getLeftoverImage(for: meal)
                                
                                if let data = meal.recipe?.image ?? leftoverImageData, let uiImage = UIImage(data: data) {
                                    Image(uiImage: uiImage)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(minWidth: 60, maxWidth: .infinity, minHeight: 40, maxHeight: .infinity)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .opacity(meal.cookingType == .leftovers ? 0.3 : 1.0)
                                } else {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(Color.blue.opacity(0.1))
                                        .frame(minWidth: 60, maxWidth: .infinity, minHeight: 40, maxHeight: .infinity)
                                        .overlay {
                                            Image(systemName: "fork.knife").foregroundStyle(.blue.opacity(0.5))
                                        }
                                }
                                
                                Text(meal.displayTitle)
                                    .font(.headline)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }                
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
    
    private static func order(_ type: MealType) -> Int { MealType.allCases.firstIndex(of: type) ?? 0 }

    private func compactRow(_ meal: PlannedMeal) -> some View {
        HStack(spacing: 12) {
            Group {
                if let data = meal.recipe?.image ?? getLeftoverImage(for: meal), let uiImage = UIImage(data: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .opacity(meal.cookingType == .leftovers ? 0.3 : 1.0)
                } else {
                    Color.blue.opacity(0.1)
                        .overlay { Image(systemName: "fork.knife").foregroundStyle(.blue.opacity(0.5)) }
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(meal.type.rawValue.capitalized)
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(meal.displayTitle)
                    .font(.headline)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func getLeftoverImage(for meal: PlannedMeal) -> Data? {
        guard meal.cookingType == .leftovers else { return nil }
        
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: meal.day?.date ?? Date()) ?? Date()

        // Find all meals from yesterday
        let yesterdaysMeals = meals.filter { Calendar.current.isDate($0.day?.date ?? .distantPast, inSameDayAs: yesterday) }
        
        // Try to grab dinner first, otherwise fallback to lunch
        if let dinnerImg = yesterdaysMeals.first(where: { $0.type == .dinner })?.recipe?.image {
            return dinnerImg
        }
        if let lunchImg = yesterdaysMeals.first(where: { $0.type == .lunch })?.recipe?.image {
            return lunchImg
        }
        
        return nil
    }
}
