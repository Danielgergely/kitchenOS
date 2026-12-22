//
//  EditIngredientsRow.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/19/26.
//
import SwiftUI

struct EditIngredientsRow: View {
    @Bindable var ingredient: Ingredient

    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Item (e.g. Flour)", text: $ingredient.name)
                    .font(.body.weight(.medium))
                    .textInputAutocapitalization(.sentences)
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Theme.warning)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove ingredient")
            }
            HStack(spacing: 12) {
                TextField("0", value: $ingredient.amount, format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 36)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Picker("Unit", selection: $ingredient.unit) {
                    ForEach(Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                Spacer()
            }
        }
        .padding(.vertical, 2)
    }
}
