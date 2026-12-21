//
//  BookActionButton.swift
//  KitchenOS
//

import SwiftUI

/// Buy / Get / Download button of a store book. `prominent` is the detail page variant.
struct BookActionButton: View {
    let action: BookAction
    var prominent = false
    let onTap: () -> Void

    var body: some View {
        if prominent {
            Button(action: onTap) {
                label.frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!isEnabled)
        } else {
            Button(action: onTap) {
                label
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(!isEnabled)
        }
    }

    @ViewBuilder
    private var label: some View {
        switch action {
        case .loading, .working:
            ProgressView().controlSize(.small)
        case .unavailable:
            Text("Not Available")
        case .buy(let price):
            Text(price)
        case .get:
            Text("Get")
        case .download:
            Label("Download", systemImage: "icloud.and.arrow.down")
        case .downloadAgain:
            Text(prominent ? "Download Again" : "In Library")
        case .pending:
            Text("Pending")
        }
    }

    private var isEnabled: Bool {
        switch action {
        case .buy, .get, .download: true
        case .downloadAgain: prominent
        case .loading, .working, .unavailable, .pending: false
        }
    }
}
