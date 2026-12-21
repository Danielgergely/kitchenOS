//
//  PantryView.swift
//  KitchenOS
//
import SwiftUI
import SwiftData
import PhotosUI
import VisionKit

struct PantryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(PantryService.self) private var pantry
    @Query(sort: \PantryItem.name) private var items: [PantryItem]

    @State private var editing: PantryEditTarget?
    @State private var showsCamera = false
    @State private var showsPhotoPicker = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var isScanning = false
    @State private var scanResult: ReceiptScanResult?
    @State private var scanError: String?

    private var useSoon: [PantryItem] { PantryStock.useSoon(items) }

    var body: some View {
        @Bindable var pantry = pantry
        NavigationStack {
            List {
                if items.isEmpty {
                    ContentUnavailableView(
                        "Pantry is empty",
                        systemImage: "cabinet",
                        description: Text("Scan a receipt or add items.")
                    )
                } else {
                    if !useSoon.isEmpty {
                        Section("Use Soon") {
                            ForEach(useSoon) { row($0) }
                        }
                    }
                    ForEach(PantryArea.allCases) { area in
                        let inArea = items.filter { $0.area == area }
                        if !inArea.isEmpty {
                            Section {
                                ForEach(inArea) { row($0) }
                            } header: {
                                Label(area.title, systemImage: area.icon)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Pantry")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        if VNDocumentCameraViewController.isSupported {
                            Button("Camera", systemImage: "camera") { showsCamera = true }
                        }
                        Button("Photo Library", systemImage: "photo.on.rectangle") { showsPhotoPicker = true }
                    } label: {
                        Label("Scan Receipt", systemImage: "doc.text.viewfinder")
                    }
                    .disabled(isScanning)

                    Button("Add Item", systemImage: "plus") { editing = .new }

                    Menu {
                        Toggle("Add Bought Items", isOn: $pantry.addsCheckedItemsToPantry)
                        Toggle("Expiry Reminders", isOn: Binding(
                            get: { pantry.expiryRemindersEnabled },
                            set: { enabled in Task { await pantry.setExpiryReminders(enabled, in: modelContext) } }
                        ))
                    } label: {
                        Label("Options", systemImage: "ellipsis.circle")
                    }
                }
            }
            .overlay {
                if isScanning {
                    ProgressView("Reading receipt…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .sheet(item: $editing) { target in
                PantryItemEditor(item: target.item)
            }
            .fullScreenCover(isPresented: $showsCamera) {
                DocumentCameraView { images in
                    showsCamera = false
                    scan(images)
                }
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: $showsPhotoPicker, selection: $photoSelection, maxSelectionCount: 5, matching: .images)
            .onChange(of: photoSelection) { _, selection in
                guard !selection.isEmpty else { return }
                photoSelection = []
                Task { await scan(selection) }
            }
            .sheet(isPresented: Binding(get: { scanResult != nil }, set: { if !$0 { scanResult = nil } })) {
                if let scanResult {
                    ReceiptReviewSheet(result: scanResult)
                }
            }
            .alert("Couldn't read the receipt", isPresented: Binding(get: { scanError != nil }, set: { if !$0 { scanError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(scanError ?? "")
            }
            .onChange(of: items.count) { pantry.rescheduleExpiryReminders(in: modelContext) }
            .onDisappear { pantry.rescheduleExpiryReminders(in: modelContext) }
        }
    }

    private func row(_ item: PantryItem) -> some View {
        Button {
            editing = .existing(item)
        } label: {
            PantryRow(item: item)
        }
        .foregroundStyle(.primary)
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) {
                pantry.remove(item, in: modelContext)
            }
            if !item.isOut {
                Button("Ran Out", systemImage: "cart.badge.plus") {
                    pantry.markOut(item, in: modelContext)
                }
                .tint(.orange)
            }
        }
    }

    private func scan(_ selection: [PhotosPickerItem]) async {
        var images: [UIImage] = []
        for item in selection {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                images.append(image)
            }
        }
        scan(images)
    }

    private func scan(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        isScanning = true
        Task {
            defer { isScanning = false }
            do {
                scanResult = try await pantry.scanReceipt(images: images)
            } catch {
                scanError = error.localizedDescription
            }
        }
    }
}

enum PantryEditTarget: Identifiable {
    case new
    case existing(PantryItem)

    var id: String {
        switch self {
        case .new: return "new"
        case .existing(let item): return item.id.uuidString
        }
    }

    var item: PantryItem? {
        if case .existing(let item) = self { return item }
        return nil
    }
}

private struct PantryRow: View {
    let item: PantryItem

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                Text(quantity)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let useBy = item.useBy, !item.isStaple {
                Text(useBy, format: .dateTime.day().month(.abbreviated))
                    .font(.subheadline)
                    .foregroundStyle(useByColor(useBy))
            }
        }
    }

    private var quantity: String {
        if item.isOut { return "Ran out" }
        if item.isStaple { return "Staple" }
        return "\(item.amount.formatted()) \(item.unit.rawValue)"
    }

    private func useByColor(_ date: Date) -> Color {
        let today = Calendar.current.startOfDay(for: Date())
        let days = Calendar.current.dateComponents([.day], from: today, to: date).day ?? 0
        if days < 0 { return .red }
        if days <= 3 { return .orange }
        return .secondary
    }
}

// MARK: - Editor

struct PantryItemEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(PantryService.self) private var pantry

    let item: PantryItem?

    @State private var name = ""
    @State private var amount = 1.0
    @State private var unit: Unit = .piece
    @State private var area: PantryArea = .cupboard
    @State private var hasUseBy = false
    @State private var useBy = Date()
    @State private var isStaple = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    HStack {
                        TextField("Amount", value: $amount, format: .number)
                            .keyboardType(.decimalPad)
                        Picker("Unit", selection: $unit) {
                            ForEach(Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .labelsHidden()
                    }
                    Picker("Area", selection: $area) {
                        ForEach(PantryArea.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    Toggle("Use-by Date", isOn: $hasUseBy)
                    if hasUseBy {
                        DatePicker("Use by", selection: $useBy, displayedComponents: .date)
                    }
                } footer: {
                    if item == nil && !hasUseBy {
                        Text("A typical shelf life is used when no date is set.")
                    }
                }
                Section {
                    Toggle("Staple", isOn: $isStaple)
                } footer: {
                    Text("Staples like salt or oil are never used up by cooking and stay off the shopping list until marked as run out.")
                }
            }
            .navigationTitle(item == nil ? "Add Item" : "Edit Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let item else { return }
        name = item.name
        amount = item.amount
        unit = item.unit
        area = item.area
        hasUseBy = item.useBy != nil
        useBy = item.useBy ?? Date()
        isStaple = item.isStaple
    }

    private func save() {
        if let item {
            pantry.update(item, name: name, amount: amount, unit: unit, area: area,
                          useBy: hasUseBy ? useBy : nil, isStaple: isStaple)
        } else {
            pantry.add(PantryAddition(name: name, amount: amount, unit: unit, area: area,
                                      useBy: hasUseBy ? useBy : nil, isStaple: isStaple), in: modelContext)
        }
        pantry.rescheduleExpiryReminders(in: modelContext)
        dismiss()
    }
}

// MARK: - Receipt review

struct ReceiptReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(PantryService.self) private var pantry

    @State private var candidates: [ReceiptCandidate]
    private let notice: String?

    init(result: ReceiptScanResult) {
        _candidates = State(initialValue: result.candidates)
        notice = result.notice
    }

    private var selectedCount: Int { candidates.filter(\.isSelected).count }

    var body: some View {
        NavigationStack {
            List {
                if candidates.isEmpty {
                    ContentUnavailableView("No items found", systemImage: "doc.text.magnifyingglass",
                                           description: Text("Try a sharper photo of the whole receipt."))
                }
                Section {
                    ForEach($candidates) { $candidate in
                        Toggle(isOn: $candidate.isSelected) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.name)
                                Text("\(candidate.amount.formatted()) \(candidate.unit.rawValue) · \(candidate.area.title)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                if !candidate.isFood {
                                    Text("Not food")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } footer: {
                    if let notice { Text(notice) }
                }
            }
            .navigationTitle("Receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(selectedCount)") {
                        pantry.commit(candidates, in: modelContext)
                        dismiss()
                    }
                    .disabled(selectedCount == 0)
                }
            }
        }
    }
}

// MARK: - Document camera

struct DocumentCameraView: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([UIImage]) -> Void

        init(onFinish: @escaping ([UIImage]) -> Void) { self.onFinish = onFinish }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onFinish((0..<scan.pageCount).map(scan.imageOfPage))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onFinish([])
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onFinish([])
        }
    }
}
