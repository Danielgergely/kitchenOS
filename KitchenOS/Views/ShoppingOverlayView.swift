//
//  ShoppingOverlayView.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/2/26.
//
import SwiftUI
import SwiftData

struct ShoppingOverlayView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ShoppingItem.createdAt) private var items: [ShoppingItem]
    
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var isExpanded = false
    @State private var showsSheet = false
    @State private var exportResult: RemindersService.ExportResult?
    @State private var showExportAlert = false
    @Namespace private var animation
    
    var body: some View {
        if sizeClass == .compact { compactBody } else { floatingBody }
    }

    // Compact: a 56 pt button above the tab bar opens the list as a sheet.
    private var compactBody: some View {
        Button {
            showsSheet = true
        } label: {
            Image(systemName: "cart.fill")
                .font(.title2)
                .foregroundStyle(.primary)
                .frame(width: 56, height: 56)
                .background(.regularMaterial, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if !items.isEmpty {
                        Text("\(items.count)")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(.blue, in: Capsule())
                    }
                }
                .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .padding(16)
        .accessibilityLabel("Shopping list")
        .accessibilityValue("\(items.count) items")
        .sheet(isPresented: $showsSheet) {
            NavigationStack {
                Group {
                    if items.isEmpty {
                        ContentUnavailableView("Empty List", systemImage: "cart")
                    } else {
                        List {
                            ForEach(items) { item in
                                Text("\(item.amount, format: .number) \(item.unit.rawValue) \(item.name)")
                            }
                            .onDelete(perform: deleteItems)
                        }
                    }
                }
                .navigationTitle("Shopping List")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showsSheet = false }
                    }
                    if !items.isEmpty {
                        ToolbarItem(placement: .bottomBar) {
                            Button(role: .destructive, action: clearList) {
                                Label("Clear", systemImage: "trash")
                            }
                        }
                        ToolbarItem(placement: .bottomBar) {
                            Button {
                                Task {
                                    exportResult = await RemindersService.shared.exportToReminders(items: items)
                                    showExportAlert = true
                                }
                            } label: {
                                Label("Export", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                }
                .alert(exportResult?.alertTitle ?? "", isPresented: $showExportAlert) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(exportResult?.alertMessage ?? "")
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var floatingBody: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                
                if isExpanded {
                    expandedView
                } else {
                    collapsedView
                }
            }
        }
        .padding(20)
    }
    
    // Collapsed Bubble
    private var collapsedView: some View {
        Button {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) {
                isExpanded = true
            }
        } label: {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 64, height: 64)
                    .shadow(radius: 10)
                
                Image(systemName: "cart.fill")
                    .font(.title2)
                    .foregroundStyle(.primary.opacity(0.6))
                
                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.blue, in: Circle())
                        .offset(x: 18, y: -18)
                }
            }
        }
        .matchedGeometryEffect(id: "cart", in: animation)
        .opacity(items.isEmpty ? 0.1 : 0.6)
    }
    
    // Expanded List
    private var expandedView: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Shopping List")
                    .font(.headline)
                Spacer()
                Button {
                    withAnimation(.spring()) { isExpanded = false }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .font(.title2)
                }
            }
            .padding()
            
            // List of Items
            List {
                ForEach(items) { item in
                    HStack {
                        Text("\(item.amount, format: .number) \(item.unit.rawValue) \(item.name)")
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                .onDelete(perform: deleteItems)
            }
            .listStyle(.plain)
            .frame(height: 300)
            
            // Footer Actions
            Divider()
            HStack(spacing: 20) {
                Button(role: .destructive, action: clearList) {
                    Label("Clear", systemImage: "trash")
                }
                
                Spacer()
                
                Button {
                    Task {
                        let result = await RemindersService.shared.exportToReminders(items: items)
                        exportResult = result
                        showExportAlert = true
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .frame(width: 320)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(radius: 20)
        .matchedGeometryEffect(id: "cart", in: animation)
        .alert(exportResult?.alertTitle ?? "", isPresented: $showExportAlert) {
            Button("OK", role: .cancel) {}
            if exportResult == .accessDenied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
        } message: {
            Text(exportResult?.alertMessage ?? "")
        }
    }

    
    private func deleteItems(offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(items[index])
        }
    }
    
    private func clearList() {
        for item in items {
            modelContext.delete(item)
        }
        withAnimation { isExpanded = false }
        showsSheet = false
    }
}
