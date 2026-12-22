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
        Button(action: onTap) { label }
            .buttonStyle(prominent ? BlockButtonStyle(fill: Theme.onBright, ink: .white)
                                   : BlockButtonStyle(fill: .white, ink: Theme.onBright, height: 44))
            .disabled(!isEnabled)
    }

    @ViewBuilder
    private var label: some View {
        switch action {
        case .loading, .working:
            ProgressView().controlSize(.small).tint(prominent ? .white : Theme.onBright)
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
