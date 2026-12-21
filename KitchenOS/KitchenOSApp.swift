//
//  KitchenOSApp.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 2/16/26.
//

import SwiftUI
import SwiftData
import CoreData
import CloudKit

@main
struct KitchenOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    // Use the singleton so AppDelegate's async accept() updates the same instance SwiftUI observes.
    let sharedPlanService = SharedPlanService.shared
    let pantryService = PantryService.shared
    let containerResult: Result<ModelContainer, Error> = makeModelContainer()

    var body: some Scene {
        WindowGroup {
            switch containerResult {
            case .success(let container):
                ContentView()
                    .modelContainer(container)
                    .task { BookPurchaseStore.shared.start(container: container) }
            case .failure(let error):
                StoreErrorView(error: error)
            }
        }
        .environment(sharedPlanService)
        .environment(pantryService)
    }
}

/// Opens the library store. Never falls back to an empty in-memory store outside tests:
/// a failure shows `StoreErrorView` instead of an app that looks like all data is gone.
private func makeModelContainer() -> Result<ModelContainer, Error> {
    let schema = Schema(versionedSchema: CurrentSchema.self)
    // Skip CloudKit while running tests — the test host has no iCloud account,
    // and creating a CloudKit-backed store there crashes before tests can run.
    let env = ProcessInfo.processInfo.environment
    let isTesting = env["XCTestConfigurationFilePath"] != nil
        || env["XCTestBundlePath"] != nil
        || NSClassFromString("XCTestCase") != nil

    func open(_ config: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(for: schema, migrationPlan: MealOSMigrationPlan.self, configurations: [config])
    }

    if isTesting {
        return Result { try open(ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)) }
    }

    do {
        return .success(try open(ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, cloudKitDatabase: .automatic)))
    } catch {
        print("❌ Opening the CloudKit store failed: \(error)")
    }

    // Same store file without CloudKit: keeps the library usable when iCloud is
    // unavailable (signed-out users, restricted devices).
    do {
        return .success(try open(ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, cloudKitDatabase: .none)))
    } catch {
        print("❌ Opening the local store failed: \(error)")
        return .failure(error)
    }
}

private struct StoreErrorView: View {
    let error: Error

    var body: some View {
        ContentUnavailableView {
            Label("Your library could not be opened", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Restart the app. If this keeps happening, update it from the App Store.")
            Text(String(describing: error))
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}

// Handles the "Join shared plan" tap from iMessage / Mail / etc.
class AppDelegate: NSObject, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Silent pushes for the shared plan (see SharedPlanSubscriptions).
        application.registerForRemoteNotifications()
        return true
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task {
            completionHandler(await SharedPlanSubscriptions.handle(userInfo) ?? .noData)
        }
    }

    // Cold-launch path: app not running when share link is tapped.
    func application(
        _ application: UIApplication,
        userDidAcceptCloudKitShareWith metadata: CKShare.Metadata
    ) {
        Task {
            await SharedPlanService.shared.accept(metadata: metadata)
        }
    }

    // Warm-launch / foreground path: register SceneDelegate so iOS calls
    // windowScene(_:userDidAcceptCloudKitShareWith:) when the app is already running.
    func application(
        _ application: UIApplication,
        configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}
