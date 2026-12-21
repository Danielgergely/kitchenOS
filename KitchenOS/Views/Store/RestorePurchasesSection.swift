//
//  RestorePurchasesSection.swift
//  KitchenOS
//

import SwiftUI

struct RestorePurchasesSection: View {
    @State private var isRestoring = false
    @State private var result: String?

    var body: some View {
        Section {
            Button {
                Task { await restore() }
            } label: {
                HStack {
                    Label("Restore Purchases", systemImage: "arrow.clockwise")
                    if isRestoring {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isRestoring)
        } header: {
            Text("Purchases")
        } footer: {
            if let result { Text(result) }
        }
    }

    private func restore() async {
        isRestoring = true
        defer { isRestoring = false }
        do {
            let store = BookPurchaseStore.shared
            try await store.restore()
            let count = store.ownedProductIds.count
            result = count == 0 ? "No purchases found." : "\(count) purchased \(count == 1 ? "book" : "books") restored."
        } catch {
            result = BookPurchaseStore.isOffline(error) ? "You're offline." : error.localizedDescription
        }
    }
}
