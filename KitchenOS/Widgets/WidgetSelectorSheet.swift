//
//  WidgetSelectorSheet.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/13/26.
//
import SwiftUI

struct WidgetSelectorSheet: View {
    @Environment(\.dismiss) var dismiss
    
    /// Compact width has one column of full-width cards, so there is no size to pick.
    var showsSizePicker = true
    /// Widgets already on the dashboard; compact width lists only the others.
    var hidden: Set<DashboardWidget> = []
    var onSelect: (DashboardWidget, WidgetSize) -> Void
    
    @State private var selectedSize: WidgetSize = .small
    
    var body: some View {
        NavigationStack {
            List {
                if showsSizePicker {
                Section {
                    Picker("Size", selection: $selectedSize) {
                        Text("Small (1x1)").tag(WidgetSize.small)
                        Text("Medium (2x1)").tag(WidgetSize.medium)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Widget Size")
                } footer: {
                    if selectedSize == .medium {
                        Text("Medium widgets will span two columns. If placed at the edge, they will automatically default to small.")
                    }
                }
                }
                
                // Widget List Section
                let available = DashboardWidget.allCases.filter { !hidden.contains($0) }
                Section("Available Widgets") {
                    if available.isEmpty {
                        Text("Every widget is already on your dashboard.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(available) { widget in
                        Button {
                            onSelect(widget, selectedSize)
                            dismiss()
                        } label: {
                            HStack {
                                Label(widget.rawValue, systemImage: widget.icon)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add Widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents(showsSizePicker ? [.large] : [.medium, .large])
    }
}
