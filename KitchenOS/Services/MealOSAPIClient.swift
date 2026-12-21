//
//  MealOSAPIClient.swift
//  KitchenOS
//
//  Talks to the mealos-api Cloudflare Worker ("MealOS Cloud"), which holds the
//  Gemini key and the monthly quotas. Every device request carries an App Attest
//  assertion; contracts are in worker/API.md.
//

import Foundation
import CryptoKit
import DeviceCheck

// MARK: - Request signing

nonisolated enum RequestSigner {
    /// `"<METHOD> <PATH>\n<time>\n<hex sha256 of body>"`, UTF-8. PATH has no host and no query.
    static func clientData(method: String, path: String, time: Int, body: Data) -> Data {
        Data("\(method) \(path)\n\(time)\n\(hexSHA256(body))".utf8)
    }

    static func clientDataHash(method: String, path: String, time: Int, body: Data) -> Data {
        Data(SHA256.hash(data: clientData(method: method, path: path, time: time, body: body)))
    }

    static func hexSHA256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Device authentication

nonisolated enum DeviceAuth: Equatable {
    case appAttest
    case devBypass(token: String, device: String)
    case none

    static var current: DeviceAuth {
        if DCAppAttestService.shared.isSupported { return .appAttest }
        #if DEBUG && targetEnvironment(simulator)
        // Never in a release build. Set it per run (TEST_RUNNER_/SIMCTL_CHILD_ prefix) or once
        // per simulator: xcrun simctl spawn booted defaults write com.danielgergely.KitchenOS MEALOS_DEV_BYPASS <token>
        let env = ProcessInfo.processInfo.environment
        if let token = env["MEALOS_DEV_BYPASS"] ?? UserDefaults.standard.string(forKey: "MEALOS_DEV_BYPASS"),
           !token.isEmpty {
            return .devBypass(token: token, device: env["MEALOS_DEV_DEVICE"] ?? "simulator")
        }
        #endif
        return .none
    }

    static var isCloudAvailable: Bool { current != .none }
}

// MARK: - Client

actor MealOSAPIClient {
    static let shared = MealOSAPIClient()

    nonisolated static let baseURL = "https://mealos-api.249dw4m8s8.workers.dev"
    nonisolated static var isAvailable: Bool { DeviceAuth.isCloudAvailable }

    private let session: URLSession
    private let encoder = JSONEncoder()
    private let decoder = MealOSAPIJSON.decoder()
    /// The previous request; the next one waits for it (the assertion counter must increase strictly).
    private var tail: Task<Void, Never>?

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: Endpoints

    func extractRecipe(_ request: RecipeExtractRequest) async throws -> ExtractedRecipe {
        try await authenticated("POST", "/v1/recipe/extract", body: encoder.encode(request), timeout: 120)
    }

    func recommend(_ request: RecommendRequest) async throws -> [LibraryRecommendationResult] {
        try await authenticated("POST", "/v1/recommend", body: encoder.encode(request), timeout: 90)
    }

    /// Turns OCR'd receipt lines into pantry items. Empty lines are dropped and the
    /// input is clipped to the Worker's limits (300 lines × 300 characters).
    func parseReceipt(
        lines: [String],
        locale: String = Locale.current.identifier,
        currency: String? = Locale.current.currency?.identifier,
        language: String? = nil
    ) async throws -> [ReceiptItem] {
        let cleaned = lines
            .map { String($0.trimmingCharacters(in: .whitespaces).prefix(ReceiptParseRequest.maxLineLength)) }
            .filter { !$0.isEmpty }
            .prefix(ReceiptParseRequest.maxLines)
        guard !cleaned.isEmpty else { return [] }
        let request = ReceiptParseRequest(lines: Array(cleaned), locale: locale, currency: currency, language: language)
        let response: ReceiptParseResponse = try await authenticated(
            "POST", "/v1/receipt/parse", body: encoder.encode(request), timeout: 90
        )
        return response.items
    }

    func quota() async throws -> QuotaStatus {
        try await authenticated("GET", "/v1/quota", body: Data(), timeout: 20)
    }

    // MARK: Admin (bearer token, no device auth)

    func adminCheck(token: String) async throws -> Bool {
        var request = makeRequest("POST", "/v1/admin/check", body: Data(), timeout: 20)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let _: OKResponse = try await decode(send(request))
            return true
        } catch MealOSAPIError.unauthorized {
            return false
        }
    }

    func adminPublish(token: String, body: Data) async throws -> AdminPublishResponse {
        var request = makeRequest("POST", "/v1/admin/publish", body: body, timeout: 180)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await decode(send(request))
    }

    // MARK: Pipeline

    private func authenticated<T: Decodable>(_ method: String, _ path: String, body: Data, timeout: TimeInterval) async throws -> T {
        let data = try await serialized {
            try await self.performAuthenticated(method, path, body: body, timeout: timeout, mayRetry: true)
        }
        return try decode(data)
    }

    /// Runs `operation` after every earlier request has finished. An actor alone doesn't
    /// serialise: calls interleave at each `await`.
    private func serialized(_ operation: @escaping @Sendable () async throws -> Data) async throws -> Data {
        let previous = tail
        let task = Task<Data, Error> {
            await previous?.value
            return try await operation()
        }
        tail = Task { _ = try? await task.value }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func performAuthenticated(_ method: String, _ path: String, body: Data, timeout: TimeInterval, mayRetry: Bool) async throws -> Data {
        var request = makeRequest(method, path, body: body, timeout: timeout)
        let auth = DeviceAuth.current

        switch auth {
        case .none:
            throw MealOSAPIError.unavailable
        case .devBypass(let token, let device):
            request.setValue(token, forHTTPHeaderField: "X-Dev-Bypass")
            request.setValue(device, forHTTPHeaderField: "X-Dev-Device")
        case .appAttest:
            let keyId = try await attestedKeyId()
            let time = Int(Date().timeIntervalSince1970)
            let hash = RequestSigner.clientDataHash(method: method, path: path, time: time, body: body)
            let assertion: Data
            do {
                assertion = try await DCAppAttestService.shared.generateAssertion(keyId, clientDataHash: hash)
            } catch let error as DCError where error.code == .invalidKey {
                KeychainStore.delete(.appAttestKeyId)
                guard mayRetry else { throw MealOSAPIError.attestationFailed(error.localizedDescription) }
                return try await performAuthenticated(method, path, body: body, timeout: timeout, mayRetry: false)
            } catch {
                throw MealOSAPIError.attestationFailed(error.localizedDescription)
            }
            request.setValue(keyId, forHTTPHeaderField: "X-Device-Key")
            request.setValue(String(time), forHTTPHeaderField: "X-Request-Time")
            request.setValue(assertion.base64EncodedString(), forHTTPHeaderField: "X-Assertion")
        }

        do {
            return try await send(request)
        } catch MealOSAPIError.unauthorized(let code, _) where mayRetry && auth == .appAttest {
            // unknown_device: the server lost the key → register a new one. Otherwise most
            // likely a counter race → a fresh assertion is enough.
            if code == "unknown_device" { KeychainStore.delete(.appAttestKeyId) }
            return try await performAuthenticated(method, path, body: body, timeout: timeout, mayRetry: false)
        }
    }

    /// The registered App Attest key, generating and registering one the first time.
    private func attestedKeyId() async throws -> String {
        if let keyId = KeychainStore.string(for: .appAttestKeyId) { return keyId }
        let service = DCAppAttestService.shared
        do {
            let keyId = try await service.generateKey()
            let challenge: AttestChallenge = try decode(
                await send(makeRequest("POST", "/v1/attest/challenge", body: Data(), timeout: 20))
            )
            let clientDataHash = Data(SHA256.hash(data: Data(challenge.challenge.utf8)))
            let attestation = try await service.attestKey(keyId, clientDataHash: clientDataHash)
            let register = AttestRegisterRequest(
                keyId: keyId, attestation: attestation.base64EncodedString(), challenge: challenge.challenge
            )
            let _: OKResponse = try decode(
                await send(makeRequest("POST", "/v1/attest/register", body: encoder.encode(register), timeout: 30))
            )
            KeychainStore.set(keyId, for: .appAttestKeyId)
            return keyId
        } catch let error as MealOSAPIError {
            throw error
        } catch {
            throw MealOSAPIError.attestationFailed(error.localizedDescription)
        }
    }

    private func makeRequest(_ method: String, _ path: String, body: Data, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: Self.baseURL + path)!)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if method != "GET" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw MealOSAPIError.timeout
            default: throw MealOSAPIError.network(error.code)
            }
        }
        guard let http = response as? HTTPURLResponse else { throw MealOSAPIError.invalidResponse }
        if (200..<300).contains(http.statusCode) { return data }
        throw Self.error(status: http.statusCode, body: data)
    }

    /// Maps a non-2xx response to a typed error.
    nonisolated static func error(status: Int, body: Data) -> MealOSAPIError {
        let parsed = try? MealOSAPIJSON.decoder().decode(APIErrorBody.self, from: body)
        let code = parsed?.error ?? "http_\(status)"
        let message = parsed?.message ?? ""
        switch (status, code) {
        case (429, "quota_exceeded"):
            return .quotaExceeded(QuotaExceeded(
                kind: parsed?.kind ?? "",
                plan: parsed?.plan ?? "free",
                quota: parsed?.quota ?? 0,
                used: parsed?.used ?? 0,
                resetsAt: parsed?.resetsAt
            ))
        case (429, _):
            return .rateLimited(retryAfter: parsed?.retryAfter)
        case (401, _):
            return .unauthorized(code: code, message: message)
        default:
            return .server(status: status, code: code, message: message)
        }
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw MealOSAPIError.invalidResponse
        }
    }
}
