//
//  SettingsView.swift
//  MealOS
//
//  Created by Daniel Gergely on 3/1/26.
//
import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import CloudKit

struct SettingsView: View {
    #if DEBUG
    @AppStorage("isAdminMode") private var isAdminMode: Bool = false
    @State private var dummyAdminToggle: Bool = false
    @State private var showingPasswordAlert = false
    @State private var adminTokenInput = ""
    @State private var adminCheckFailed = false
    #endif

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    private let pantry = PantryService.shared
    @Query private var allRecipes: [Recipe]
    @Query private var allBooks: [RecipeBook]
    @Query private var members: [HouseholdMember]

    @State private var showingPreferencesSheet = false
    @State private var showsHousehold = false

    @AppStorage("remindersListName") private var remindersListName: String = "MealOS"
    @AppStorage(RecipeLanguage.storageKey) private var recipeLanguageRaw: String = RecipeLanguage.automatic.rawValue
    @AppStorage(AIProvider.storageKey) private var aiProviderRaw: String = AIProvider.automatic.rawValue
    @AppStorage(OllamaSettings.serverURLKey) private var ollamaServerURL: String = ""
    @AppStorage(OllamaSettings.modelKey) private var ollamaModel: String = OllamaSettings.defaultModel
    @State private var connectionStatus: ConnectionStatus?
    @State private var cloudQuota: QuotaStatus?
    @State private var cloudQuotaError: String?

    private let sharing: CloudKitSharingCoordinator = .shared

    var body: some View {
        NavigationStack {
            ThemedForm {
                // --- ICLOUD ACCOUNT SECTION ---
                // Note on "Sign in with Apple": not used here because CloudKit IS the identity
                // system. Your iCloud account (Apple ID) authenticates you automatically —
                // there's no separate login needed, just like in the Notes or Calendar apps.
                // What the user controls is whether iCloud sync is active or not.
                Section(
                    header: Text("iCloud & Sharing"),
                    footer: iCloudFooter
                ) {
                    LabeledContent {
                        iCloudStatusBadge
                    } label: {
                        Label("iCloud", systemImage: "person.icloud")
                    }

                    LabeledContent {
                        Text(sharedPlanStatus).foregroundStyle(.secondary)
                    } label: {
                        Label("Shared Meal Plan", systemImage: "person.2")
                    }

                    if sharing.iCloudStatus == .noAccount || sharing.iCloudStatus == .restricted {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Label("Open Settings to Sign In", systemImage: "arrow.up.right.square")
                        }
                    }
                }
                .onAppear { Task { await sharing.checkAccountStatus() } }

                // --- PERSONALIZATION SECTION ---
                Section(header: Text("Personalization"), footer: Text("Teach MealOS about your tastes to get better AI meal suggestions.")) {
                    Button {
                        showingPreferencesSheet = true
                    } label: {
                        Label("Taste Profile & Preferences", systemImage: "person.crop.circle.badge.questionmark")
                            .foregroundStyle(.primary)
                    }
                }

                Section {
                    NavigationLink {
                        HouseholdSettingsView()
                    } label: {
                        LabeledContent {
                            Text("\(HouseholdStore.roster(members).count)")
                        } label: {
                            Label("Household", systemImage: "person.3")
                        }
                    }
                }
                .navigationDestination(isPresented: $showsHousehold) { HouseholdSettingsView() }
                #if DEBUG
                .onAppear { if ["household", "memberEditor"].contains(SampleData.screen ?? "") { showsHousehold = true } }
                #endif

                aiEngineSection

                // --- PANTRY SECTION ---
                Section {
                    Toggle(isOn: Binding(get: { pantry.addsCheckedItemsToPantry }, set: { pantry.addsCheckedItemsToPantry = $0 })) {
                        Label("Add Bought Items", systemImage: "cart.badge.plus")
                    }
                    Toggle(isOn: Binding(
                        get: { pantry.expiryRemindersEnabled },
                        set: { enabled in Task { await pantry.setExpiryReminders(enabled, in: modelContext) } }
                    )) {
                        Label("Expiry Reminders", systemImage: "bell.badge")
                    }
                } header: {
                    Text("Pantry")
                } footer: {
                    Text("Checked-off shopping items go into the pantry. Expiry reminders send a morning notification listing what expires tomorrow.")
                }

                // --- RECIPE EXTRACTION SECTION ---
                Section(
                    header: Text("Recipe Language"),
                    footer: Text("Recipes extracted from a URL or image are translated into this language so the whole recipe stays consistent.")
                ) {
                    Picker(selection: $recipeLanguageRaw) {
                        ForEach(RecipeLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang.rawValue)
                        }
                    } label: {
                        Label("Extraction Language", systemImage: "character.bubble")
                    }
                }

                // --- INTEGRATIONS SECTION ---
                Section {
                    LabeledContent {
                        TextField("List Name", text: $remindersListName)
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Label("List", systemImage: "list.bullet.rectangle.portrait")
                    }
                } header: {
                    Text("Reminders")
                } footer: {
                    Text("The shopping list is sent to this list in the Reminders app.")
                }

                RestorePurchasesSection()

                // --- ABOUT SECTION ---
                Section("About") {
                    LabeledContent("Version", value: appVersion)
                    if let privacy = URL(string: "https://gracelabs.dev/mealos/privacy") {
                        Link(destination: privacy) {
                            Label("Privacy Policy", systemImage: "hand.raised")
                        }
                    }
                    if let support = URL(string: "https://gracelabs.dev/mealos/support") {
                        Link(destination: support) {
                            Label("Support", systemImage: "questionmark.circle")
                        }
                    }
                }

                // --- DEVELOPER SECTION (debug builds only) ---
                #if DEBUG
                Section(header: Text("Developer")) {
                    Toggle(isOn: $dummyAdminToggle) {
                        Label("Admin Mode", systemImage: "person.badge.key.fill")
                    }
                    .onChange(of: dummyAdminToggle) { _, newValue in
                        if newValue && !isAdminMode {
                            showingPasswordAlert = true
                            dummyAdminToggle = false
                        } else if !newValue {
                            isAdminMode = false
                        }
                    }
                }
                #endif
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await loadCloudQuota() }
            #if DEBUG
            .onAppear {
                dummyAdminToggle = isAdminMode && KeychainStore.string(for: .adminToken) != nil
                isAdminMode = dummyAdminToggle
            }
            #endif

            // MARK: - Sheets & Alerts

            .sheet(isPresented: $showingPreferencesSheet) {
                UserPreferencesSheet()
            }

            #if DEBUG
            .alert("Admin Access", isPresented: $showingPasswordAlert) {
                SecureField("Admin Token", text: $adminTokenInput)
                Button("Cancel", role: .cancel) {
                    adminTokenInput = ""
                    dummyAdminToggle = isAdminMode
                }
                Button("Verify") {
                    let token = adminTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    adminTokenInput = ""
                    Task { await unlockAdmin(token: token) }
                }
            } message: {
                Text("Enter the MealOS Cloud admin token to enable publishing tools.")
            }
            .alert("Admin token not accepted", isPresented: $adminCheckFailed) {
                Button("OK", role: .cancel) { }
            }
            #endif
        }
    }

    @ViewBuilder
    private var aiEngineSection: some View {
        // --- AI ENGINE SECTION ---
        Section(header: Text("AI Engine"), footer: aiEngineFooter) {
            Picker(selection: $aiProviderRaw) {
                ForEach(AIProvider.allCases.filter(\.isAvailable)) { provider in
                    Text(provider.displayName).tag(provider.rawValue)
                }
            } label: {
                Label("Provider", systemImage: "cpu")
            }

            if aiProviderRaw == AIProvider.automatic.rawValue {
                LabeledContent {
                    if let reason = OnDeviceModel.unavailableReason {
                        Text(reason).foregroundStyle(.secondary)
                    } else {
                        Label("Available", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Theme.ink)
                            .labelStyle(.titleAndIcon)
                    }
                } label: {
                    Label("Apple Intelligence", systemImage: "apple.intelligence")
                }
            }

            if aiProviderRaw != AIProvider.gemini.rawValue {
                LabeledContent {
                    TextField("Server", text: $ollamaServerURL, prompt: Text(serverPrompt))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                } label: {
                    Label("Server", systemImage: "desktopcomputer")
                }
                LabeledContent {
                    TextField("Model", text: $ollamaModel, prompt: Text(OllamaSettings.defaultModel))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                } label: {
                    Label("Model", systemImage: "shippingbox")
                }
                Button {
                    Task { await testOllamaConnection() }
                } label: {
                    LabeledContent {
                        connectionStatusView
                    } label: {
                        Label("Test Connection", systemImage: "antenna.radiowaves.left.and.right")
                    }
                }
                .tint(.primary)
                .disabled(connectionStatus == .checking)
            }

            if MealOSAPIClient.isAvailable && aiProviderRaw != AIProvider.local.rawValue {
                cloudQuotaRows
            }
        }
        .onChange(of: ollamaServerURL) { connectionStatus = nil }
        .onChange(of: ollamaModel) { connectionStatus = nil }
    }

    private var serverPrompt: String {
        aiProviderRaw == AIProvider.automatic.rawValue ? "Optional" : "http://100.x.y.z:11434"
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(version) (\(build))"
    }

    private var sharedPlanStatus: String {
        if sharing.ownsSharedPlan { return "Shared by you" }
        if sharing.isInSharedPlan { return "Joined" }
        return "Not shared"
    }

    // MARK: - Admin

    #if DEBUG
    private func unlockAdmin(token: String) async {
        guard !token.isEmpty, (try? await MealOSAPIClient.shared.adminCheck(token: token)) == true else {
            adminCheckFailed = true
            return
        }
        KeychainStore.set(token, for: .adminToken)
        isAdminMode = true
        dummyAdminToggle = true
    }
    #endif

    // MARK: - MealOS Cloud quota

    private func loadCloudQuota() async {
        guard MealOSAPIClient.isAvailable else { return }
        do {
            cloudQuota = try await MealOSAPIClient.shared.quota()
            cloudQuotaError = nil
        } catch is CancellationError {
        } catch {
            cloudQuotaError = error.localizedDescription
        }
    }

    @ViewBuilder
    private var cloudQuotaRows: some View {
        if let quota = cloudQuota {
            quotaRow("Cloud Recipe Imports", systemImage: "icloud.and.arrow.down", usage: quota.recipe)
            quotaRow("Cloud Receipt Scans", systemImage: "receipt", usage: quota.receipt)
            quotaRow("Cloud Suggestions", systemImage: "sparkles", usage: quota.recommend)
            if let reset = quota.recipe.resetsAt {
                LabeledContent {
                    Text(MealOSAPIError.resetFormat(reset))
                } label: {
                    Label("Resets", systemImage: "calendar")
                }
            }
        } else if let cloudQuotaError {
            LabeledContent {
                Text(cloudQuotaError).foregroundStyle(.secondary)
            } label: {
                Label("MealOS Cloud", systemImage: "icloud.slash")
            }
        }
    }

    private func quotaRow(_ title: String, systemImage: String, usage: QuotaUsage) -> some View {
        LabeledContent {
            Text("\(usage.used) of \(usage.quota) used")
                .monospacedDigit()
                .foregroundStyle(usage.used >= usage.quota ? Theme.warning : .secondary)
        } label: {
            Label(title, systemImage: systemImage)
        }
    }

    // MARK: - AI Engine

    enum ConnectionStatus: Equatable {
        case checking
        case ready
        case failed(String)
    }

    private func testOllamaConnection() async {
        connectionStatus = .checking
        do {
            let client = try OllamaClient.fromSettings()
            let installed = try await client.installedModels()
            connectionStatus = client.isModelInstalled(in: installed)
                ? .ready
                : .failed("Connected, but “\(client.model)” isn't installed. On the Mac run: ollama pull \(client.model)")
        } catch {
            connectionStatus = .failed(error.localizedDescription)
        }
    }

    @ViewBuilder
    private var connectionStatusView: some View {
        switch connectionStatus {
        case .checking:
            ProgressView().scaleEffect(0.8)
        case .ready:
            Label("Ready", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.ink)
                .labelStyle(.titleAndIcon)
        case .failed:
            Label("Failed", systemImage: "xmark.circle.fill")
                .foregroundStyle(Theme.warning)
                .labelStyle(.titleAndIcon)
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private var aiEngineFooter: some View {
        if case .failed(let message) = connectionStatus {
            Text(message).foregroundStyle(Theme.warning)
        } else if aiProviderRaw == AIProvider.automatic.rawValue {
            Text("Imports use Apple's on-device model where Apple Intelligence is available, then your Mac if a server is entered, then MealOS Cloud while this month's free cloud imports last, then simple text rules that work offline. Suggestions use your Mac if set, then MealOS Cloud, then rules based on your preferences.")
        } else if aiProviderRaw == AIProvider.local.rawValue {
            Text("Photo and web imports and meal suggestions run on Ollama on your Mac, for free. The Mac must be awake and reachable from this device. Recommended: connect both devices with Tailscale and enter the Mac's Tailscale address here, e.g. http://100.x.y.z:11434. Ollama has no password, so don't expose it to shared Wi-Fi.")
        } else {
            Text("Imports and suggestions run on MealOS Cloud. When this month's free cloud imports are used up, imports run on this device.")
        }
    }

    // MARK: - Sub-views

    @ViewBuilder
    private var iCloudStatusBadge: some View {
        switch sharing.iCloudStatus {
        case .available:
            Label("Signed In", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.ink)
                .labelStyle(.titleAndIcon)
        case .noAccount:
            Label("Not Signed In", systemImage: "xmark.circle.fill")
                .foregroundStyle(Theme.warning)
                .labelStyle(.titleAndIcon)
        case .restricted:
            Label("Restricted", systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(Theme.warning)
                .labelStyle(.titleAndIcon)
        case .temporarilyUnavailable:
            Label("Temporarily Unavailable", systemImage: "clock.badge.exclamationmark")
                .foregroundStyle(Theme.warning)
                .labelStyle(.titleAndIcon)
        default:
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.8)
                Text("Checking…").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var iCloudFooter: some View {
        switch sharing.iCloudStatus {
        case .available:
            Text("Your data syncs automatically across all your devices via your Apple ID. To sign out, go to Settings → Apple ID.")
        case .noAccount:
            Text("Sign in to iCloud to sync your meal plan across devices and share it with others.")
        default:
            Text("MealOS uses your iCloud account (Apple ID) for sync and sharing — no separate login needed.")
        }
    }
}
