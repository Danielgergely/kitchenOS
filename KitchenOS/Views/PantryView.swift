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
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsPhotoPicker = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var isScanning = false
    @State private var scanResult: ReceiptScanResult?
    @State private var scanError: String?
    @State private var areaFilter: PantryArea?
    @State private var search = ""

    private var matching: [PantryItem] {
        search.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
    private var useSoon: [PantryItem] { PantryStock.useSoon(matching) }

    var body: some View {
        @Bindable var pantry = pantry
        NavigationStack {
            Group {
                if items.isEmpty { emptyState } else { grid }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .themedGround()
            .navigationTitle("Pantry")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $search, prompt: "Search pantry")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    scanMenu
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
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                }
            }
            .sheet(item: $editing) { target in
                PantryItemEditor(item: target.item)
                    .presentationDetents([.large])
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
            #if DEBUG
            .onAppear {
                switch SampleData.screen {
                case "receipt": scanResult = SampleData.sampleReceipt
                case "pantryEditor": editing = items.first.map { .existing($0) } ?? .new
                default: break
                }
            }
            #endif
        }
    }

    private var scanMenu: some View {
        Menu {
            if VNDocumentCameraViewController.isSupported {
                Button("Camera", systemImage: "camera") { showsCamera = true }
            }
            Button("Photo Library", systemImage: "photo.on.rectangle") { showsPhotoPicker = true }
        } label: {
            Label("Scan Receipt", systemImage: "doc.text.viewfinder")
        }
        .disabled(isScanning)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Pantry is empty", systemImage: "refrigerator")
        } description: {
            Text("Photograph a receipt and your groceries fill the pantry for you.")
        } actions: {
            VStack(spacing: 10) {
                if VNDocumentCameraViewController.isSupported {
                    Button { showsCamera = true } label: { Label("Scan a Receipt", systemImage: "doc.text.viewfinder") }
                        .buttonStyle(.block)
                } else {
                    Button { showsPhotoPicker = true } label: { Label("Choose Receipt Photo", systemImage: "photo.on.rectangle") }
                        .buttonStyle(.block)
                }
                Button("Add Item Manually") { editing = .new }
                    .buttonStyle(BlockButtonStyle(fill: Theme.card, ink: Theme.ink, height: 50))
            }
            .frame(maxWidth: 320)
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ChipPicker(options: [(PantryArea?.none, "All")] + PantryArea.allCases.map { (PantryArea?.some($0), $0.title) },
                           selection: $areaFilter)
                Group {
                    if matching.isEmpty {
                        ContentUnavailableView.search(text: search).padding(.vertical, 24)
                    } else if let areaFilter {
                        let inArea = matching.filter { $0.area == areaFilter }
                        if inArea.isEmpty {
                            ContentUnavailableView("Nothing in the \(areaFilter.title.lowercased())", systemImage: areaFilter.icon)
                                .padding(.vertical, 24)
                        } else {
                            tiles(byDate(inArea))
                        }
                    } else {
                        let soonIDs = Set(useSoon.map(\.id))
                        if !useSoon.isEmpty { section("Use soon", useSoon) }
                        ForEach(PantryArea.allCases) { area in
                            let inArea = matching.filter { $0.area == area && !soonIDs.contains($0.id) }
                            if !inArea.isEmpty { section(area.title, byDate(inArea)) }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
    }

    /// Soonest first; items without a date after them, by name.
    private func byDate(_ items: [PantryItem]) -> [PantryItem] {
        items.sorted { ($0.useBy ?? .distantFuture, $0.name) < ($1.useBy ?? .distantFuture, $1.name) }
    }

    private func section(_ title: String, _ items: [PantryItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: title).padding(.leading, 4)
            tiles(items)
        }
    }

    private func tiles(_ items: [PantryItem]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 150), spacing: 10)], spacing: 10) {
            ForEach(items) { item in
                Button { editing = .existing(item) } label: { PantryTile(item: item) }
                    .buttonStyle(.pressable)
                    .contextMenu {
                        if !item.isOut {
                            Button("Ran Out", systemImage: "cart.badge.plus") { pantry.markOut(item, in: modelContext) }
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { pantry.remove(item, in: modelContext) }
                    }
            }
        }
        .animation(.snappy, value: items.count)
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

/// "Expired", "Today", "Tomorrow", "5 days", else a date.
enum UseByText {
    static func days(until date: Date, now: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    static func text(_ date: Date, now: Date = Date()) -> String {
        let days = days(until: date, now: now)
        switch days {
        case ..<0: return "Expired"
        case 0: return "Today"
        case 1: return "Tomorrow"
        case 2...14: return "\(days) days"
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }

    /// Today, tomorrow and expired are orange, two and three days yellow.
    static func style(_ date: Date, now: Date = Date()) -> BlockStyle {
        switch days(until: date, now: now) {
        case ...1: .orange
        case 2...3: .yellow
        default: .card
        }
    }
}

private struct PantryTile: View {
    let item: PantryItem

    private var useBy: Date? {
        guard !item.isStaple, !item.isOut, let date = item.useBy, UseByText.days(until: date) <= 14 else { return nil }
        return date
    }

    var body: some View {
        let style = useBy.map { UseByText.style($0) } ?? .card
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(headline).font(.block(.title3, .black)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if item.isStaple { Image(systemName: "pin.fill").font(.caption).accessibilityLabel("Staple") }
            }
            Text(detail).font(.block(.subheadline, .bold)).lineLimit(2).opacity(style == .card ? 0.8 : 1)
        }
        .foregroundStyle(style.ink)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .background(style.fill, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var amount: String { item.isOut ? "Ran out" : item.unit.quantity(item.amount) }
    /// Food due within two weeks leads with its days, the rest with its name.
    private var headline: String { useBy.map { UseByText.text($0) } ?? item.name }
    private var detail: String { useBy == nil ? amount : "\(item.name), \(amount)" }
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
            ThemedForm {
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
                if let item {
                    Section {
                        if !item.isOut {
                            Button("Ran Out", systemImage: "cart.badge.plus") {
                                pantry.markOut(item, in: modelContext)
                                dismiss()
                            }
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            dismiss()
                            pantry.remove(item, in: modelContext)
                        }
                    }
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
            ThemedList {
                if candidates.isEmpty {
                    ContentUnavailableView("No items found", systemImage: "doc.text.magnifyingglass",
                                           description: Text("Try a sharper photo of the whole receipt, laid flat in good light."))
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach($candidates) { $candidate in
                            ReceiptCandidateRow(candidate: $candidate)
                        }
                        .onDelete { candidates.remove(atOffsets: $0) }
                    } header: {
                        Text("\(candidates.count) items found")
                    } footer: {
                        if let notice { Text(notice) }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Review Receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaBar(edge: .bottom) {
                Button {
                    pantry.commit(candidates, in: modelContext)
                    dismiss()
                } label: {
                    Text(selectedCount == 0 ? "Select Items to Add" : "Add \(selectedCount) \(selectedCount == 1 ? "Item" : "Items")")
                }
                .buttonStyle(.block)
                .disabled(selectedCount == 0)
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
        }
        .presentationDetents([.large])
    }
}

private struct ReceiptCandidateRow: View {
    @Binding var candidate: ReceiptCandidate

    private var useByBinding: Binding<Date> {
        Binding(
            get: {
                candidate.useBy ?? PantryExpiry.useBy(addedAt: Date(), keepDays: candidate.keepsDays
                    ?? PantryExpiry.defaultKeepDays(category: PantryExpiry.guessCategory(candidate.name), area: candidate.area))
            },
            set: { candidate.useBy = $0 }
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                candidate.isSelected.toggle()
            } label: {
                Image(systemName: candidate.isSelected ? "checkmark.square.fill" : "square")
                    .font(.title2)
                    .foregroundStyle(candidate.isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(candidate.name)
            .accessibilityValue(candidate.isSelected ? "Selected" : "Not selected")

            VStack(alignment: .leading, spacing: 8) {
                TextField("Name", text: $candidate.name)
                    .font(.body.weight(.semibold))
                    .submitLabel(.done)
                HStack(spacing: 8) {
                    TextField("Amount", value: $candidate.amount, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .padding(.horizontal, 12)
                        .frame(width: 80, height: 36)
                        .background(Theme.ground, in: Capsule())
                    Picker("Unit", selection: $candidate.unit) {
                        ForEach(Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    Spacer(minLength: 0)
                    Picker("Area", selection: $candidate.area) {
                        ForEach(PantryArea.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }
                if candidate.isFood {
                    DatePicker("Use by", selection: useByBinding, displayedComponents: .date)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Not food", systemImage: "bag")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !candidate.sourceLine.isEmpty {
                    Text(candidate.sourceLine)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .opacity(candidate.isSelected ? 1 : 0.5)
        .animation(.snappy, value: candidate.isSelected)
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
