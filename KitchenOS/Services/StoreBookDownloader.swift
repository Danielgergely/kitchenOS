//
//  StoreBookDownloader.swift
//  KitchenOS
//
//  Downloads and imports Recipe Store books. Every download goes through the Worker's
//  /v1/store/download (worker/API.md); paid books send the StoreKit transaction JWS.
//

import Foundation
import SwiftData

protocol StoreBookDownloading {
    func download(_ book: StoreRecipeBook, signedTransaction: String?) async throws -> TransferBackup
}

protocol StoreBookImporting {
    func isInLibrary(storeBookId: UUID) -> Bool
    func importBook(_ backup: TransferBackup, storeBookId: UUID, overwrite: Bool) throws
}

nonisolated struct StoreDownloadRequest: Encodable, Sendable {
    let bookId: String
    let signedTransaction: String?
}

nonisolated struct StoreDownloadResponse: Decodable, Sendable {
    let bookId: String
    let url: URL
    let expiresAt: Date?
    let transactionId: String?
}

extension MealOSAPIClient {
    func storeDownload(bookId: UUID, signedTransaction: String?) async throws -> StoreDownloadResponse {
        let body = try JSONEncoder().encode(
            StoreDownloadRequest(bookId: bookId.uuidString.lowercased(), signedTransaction: signedTransaction)
        )
        return try await authenticated("POST", "/v1/store/download", body: body, timeout: 30)
    }
}

struct WorkerBookDownloader: StoreBookDownloading {
    var client: MealOSAPIClient = .shared
    var session: URLSession = .shared

    func download(_ book: StoreRecipeBook, signedTransaction: String?) async throws -> TransferBackup {
        let link = try await client.storeDownload(bookId: book.id, signedTransaction: signedTransaction)
        let (data, response) = try await session.data(from: link.url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw BookStoreError.downloadFailed
        }
        do {
            return try JSONDecoder().decode(TransferBackup.self, from: data)
        } catch {
            throw BookStoreError.downloadFailed
        }
    }
}

/// Imports into the app's main context, the one SwiftUI views read.
struct SwiftDataBookImporter: StoreBookImporting {
    let context: ModelContext

    func isInLibrary(storeBookId: UUID) -> Bool {
        let descriptor = FetchDescriptor<RecipeBook>(predicate: #Predicate { $0.storefrontId == storeBookId })
        return ((try? context.fetchCount(descriptor)) ?? 0) > 0
    }

    /// Imports the backup, then links the imported book to its storefront id (by the book's id, not its title).
    func importBook(_ backup: TransferBackup, storeBookId: UUID, overwrite: Bool) throws {
        try DataExchangeService.executeImport(backup: backup, context: context, overwrite: overwrite)
        guard let bookId = backup.books.first?.id else { return }
        let descriptor = FetchDescriptor<RecipeBook>(predicate: #Predicate { $0.id == bookId })
        if let imported = try context.fetch(descriptor).first {
            imported.storefrontId = storeBookId
            try context.save()
        }
    }
}
