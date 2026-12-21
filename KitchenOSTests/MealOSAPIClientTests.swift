//
//  MealOSAPIClientTests.swift
//  KitchenOSTests
//
//  Client side of the mealos-api contract (worker/API.md): request signing,
//  error decoding and receipt decoding. No network, except `LiveWorkerTests`,
//  which only runs when MEALOS_DEV_BYPASS is set (TEST_RUNNER_MEALOS_DEV_BYPASS).
//

import Foundation
import Testing
@testable import KitchenOS

struct RequestSignerTests {

    @Test func emptyBodyHashesToTheKnownSHA256() {
        #expect(RequestSigner.hexSHA256(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    @Test func getClientDataMatchesTheContract() {
        let data = RequestSigner.clientData(method: "GET", path: "/v1/quota", time: 1766349000, body: Data())
        #expect(String(decoding: data, as: UTF8.self)
                == "GET /v1/quota\n1766349000\ne3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        // Vector computed with `shasum -a 256`.
        let hash = RequestSigner.clientDataHash(method: "GET", path: "/v1/quota", time: 1766349000, body: Data())
        #expect(hash.map { String(format: "%02x", $0) }.joined()
                == "224ee3a3a327e53542c5318a37ac2f2e5f341f50c76e239d3421ac68debc9fcc")
    }

    @Test func postHashesTheExactBodyBytes() {
        let body = Data(#"{"lines":["x"]}"#.utf8)
        let data = RequestSigner.clientData(method: "POST", path: "/v1/receipt/parse", time: 1766349000, body: body)
        #expect(String(decoding: data, as: UTF8.self)
                == "POST /v1/receipt/parse\n1766349000\n2fd0c5d2f89e6dac791b0057e9c444010a51a2ea305c0539e1ef18676ad400ce")
        let hash = RequestSigner.clientDataHash(method: "POST", path: "/v1/receipt/parse", time: 1766349000, body: body)
        #expect(hash.map { String(format: "%02x", $0) }.joined()
                == "bfbe6295882a63c96d795bb5fdfdc90623e70be374873ef21dd6e9e3bd13aad8")
    }
}

struct MealOSAPIErrorTests {

    @Test func quotaExceededDecodesQuotaAndResetDate() throws {
        let body = Data("""
        {"error":"quota_exceeded","message":"Monthly quota reached","kind":"recipe","plan":"free",
         "quota":5,"used":5,"resetsAt":"2027-01-01T00:00:00.000Z"}
        """.utf8)
        let error = MealOSAPIClient.error(status: 429, body: body)
        guard case .quotaExceeded(let quota) = error else {
            Issue.record("expected quotaExceeded, got \(error)")
            return
        }
        #expect(quota.kind == "recipe")
        #expect(quota.quota == 5)
        #expect(quota.used == 5)
        #expect(quota.resetsAt == Date(timeIntervalSince1970: 1798761600))
        #expect(error.errorDescription?.hasPrefix("You've used your 5 free cloud recipe imports this month.") == true)
        #expect(!error.isConnectivityProblem)
    }

    @Test func rateLimitIsNotAQuotaError() {
        let body = Data(#"{"error":"rate_limited","message":"slow down","retryAfter":12}"#.utf8)
        #expect(MealOSAPIClient.error(status: 429, body: body) == .rateLimited(retryAfter: 12))
    }

    @Test func unauthorizedKeepsTheCode() {
        let body = Data(#"{"error":"unknown_device","message":"Unknown device key"}"#.utf8)
        #expect(MealOSAPIClient.error(status: 401, body: body)
                == .unauthorized(code: "unknown_device", message: "Unknown device key"))
    }

    @Test func nonJSONBodyStillGivesATypedError() {
        let error = MealOSAPIClient.error(status: 502, body: Data("Bad gateway".utf8))
        #expect(error == .server(status: 502, code: "http_502", message: ""))
        #expect(error.isConnectivityProblem)
    }

    @Test func quotaResponseDecodes() throws {
        let json = Data("""
        { "plan": "free", "month": "2026-12",
          "recipe":    { "quota": 5,  "used": 1, "resetsAt": "2027-01-01T00:00:00.000Z" },
          "receipt":   { "quota": 3,  "used": 0, "resetsAt": "2027-01-01T00:00:00.000Z" },
          "recommend": { "quota": 30, "used": 0, "resetsAt": "2027-01-01T00:00:00.000Z" } }
        """.utf8)
        let status = try MealOSAPIJSON.decoder().decode(QuotaStatus.self, from: json)
        #expect(status.recipe == QuotaUsage(quota: 5, used: 1, resetsAt: Date(timeIntervalSince1970: 1798761600)))
        #expect(status.recommend.quota == 30)
    }
}

struct ReceiptDecodingTests {

    static let fixture = """
    { "items": [
      { "name": "cream", "amount": 2.5, "unit": "dl", "area": "fridge", "keepsDays": 10, "isFood": true,
        "sourceLine": "M-Bud Rahm 2.5dl 1.95" },
      { "name": "bag", "amount": 1, "unit": "piece", "area": "cupboard", "keepsDays": 365, "isFood": false,
        "sourceLine": "Tragtasche 0.30" },
      { "name": "frozen peas", "amount": 500, "unit": "g", "area": "garage", "keepsDays": 300, "isFood": true,
        "sourceLine": "Erbsen TK 500g / 2 x 2.40" }
    ] }
    """

    @Test func decodesItemsPerContract() throws {
        let response = try MealOSAPIJSON.decoder().decode(ReceiptParseResponse.self, from: Data(Self.fixture.utf8))
        #expect(response.items.count == 3)
        #expect(response.items[0] == ReceiptItem(
            name: "cream", amount: 2.5, unit: "dl", area: .fridge, keepsDays: 10, isFood: true,
            sourceLine: "M-Bud Rahm 2.5dl 1.95"
        ))
        #expect(response.items[1].isFood == false)
        #expect(Unit(rawValue: response.items[0].unit) == .dl)
    }

    @Test func unknownAreaFallsBackToCupboard() throws {
        let response = try MealOSAPIJSON.decoder().decode(ReceiptParseResponse.self, from: Data(Self.fixture.utf8))
        #expect(response.items[2].area == .cupboard)
    }

    @Test func emptyItemsDecode() throws {
        let response = try MealOSAPIJSON.decoder().decode(ReceiptParseResponse.self, from: Data(#"{"items":[]}"#.utf8))
        #expect(response.items.isEmpty)
    }

    @Test func requestEncodesTheContractKeys() throws {
        let request = ReceiptParseRequest(lines: ["Milch 1l 1.60"], locale: "de_CH", currency: "CHF", language: "English")
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        #expect(object?["lines"] as? [String] == ["Milch 1l 1.60"])
        #expect(object?["locale"] as? String == "de_CH")
        #expect(object?["currency"] as? String == "CHF")
    }
}

/// Real requests against the live Worker through the dev bypass. Skipped unless the
/// token is in the environment, so normal runs don't spend the monthly quota.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MEALOS_DEV_BYPASS"] != nil))
struct LiveWorkerTests {

    @Test func extractsARecipeFromText() async throws {
        let request = RecipeExtractRequest(
            source: .text,
            text: """
            Pancakes
            200 g flour
            2 eggs
            300 ml milk
            1 pinch salt
            Whisk everything into a smooth batter. Fry thin pancakes in a hot buttered pan, 1 minute per side.
            """,
            language: "English",
            availableTags: ["Vegetarian", "Quick"]
        )
        let recipe = try await MealOSAPIClient.shared.extractRecipe(request)
        print("LIVE recipe: \(recipe.title ?? "-") / \(recipe.ingredients?.count ?? 0) ingredients / tags \(recipe.tags ?? [])")
        #expect(recipe.title?.isEmpty == false)
        #expect((recipe.ingredients?.count ?? 0) >= 3)
    }

    @Test func parsesAReceipt() async throws {
        let items = try await MealOSAPIClient.shared.parseReceipt(
            lines: ["MIGROS", "M-Bud Rahm 2.5dl 1.95", "Bio Eier 6 Stk 5.20", "Tragtasche 0.30", "Total CHF 7.45"],
            locale: "de_CH",
            currency: "CHF",
            language: "English"
        )
        print("LIVE receipt: " + items.map { "\($0.name) \($0.amount) \($0.unit) \($0.area.rawValue) food=\($0.isFood)" }.joined(separator: "; "))
        #expect(items.contains { $0.isFood && $0.area == .fridge })
        #expect(items.contains { !$0.isFood })
    }

    @Test func readsTheQuota() async throws {
        let quota = try await MealOSAPIClient.shared.quota()
        print("LIVE quota: plan \(quota.plan), recipe \(quota.recipe.used)/\(quota.recipe.quota), receipt \(quota.receipt.used)/\(quota.receipt.quota)")
        #expect(quota.recipe.quota > 0)
    }
}
