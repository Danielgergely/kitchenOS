//
//  ReceiptScanning.swift
//  KitchenOS
//
//  Receipt → pantry candidates: MealOS Cloud first, then the on-device model,
//  then plain rules. The user reviews the candidates before anything is saved.
//

import Foundation

struct ReceiptCandidate: Identifiable, Equatable {
    let id: UUID
    var name: String
    var amount: Double
    var unit: Unit
    var area: PantryArea
    /// From the receipt AI; nil = use the category default.
    var keepsDays: Int?
    /// Set when the user picks a date in the review; wins over `keepsDays`.
    var useBy: Date?
    var isFood: Bool
    var sourceLine: String
    var isSelected: Bool

    init(id: UUID = UUID(), name: String, amount: Double, unit: Unit, area: PantryArea,
         keepsDays: Int? = nil, isFood: Bool = true, sourceLine: String = "", isSelected: Bool? = nil) {
        self.id = id
        self.name = name
        self.amount = amount > 0 ? amount : 1
        self.unit = unit
        self.area = area
        self.keepsDays = (keepsDays ?? 0) > 0 ? keepsDays : nil
        self.isFood = isFood
        self.sourceLine = sourceLine
        self.isSelected = isSelected ?? isFood
    }

    init(_ item: ReceiptItem) {
        self.init(
            name: item.name,
            amount: item.amount,
            unit: Unit(rawValue: item.unit.lowercased()) ?? .piece,
            area: PantryArea(rawValue: item.area.rawValue) ?? .cupboard,
            keepsDays: item.keepsDays,
            isFood: item.isFood,
            sourceLine: item.sourceLine
        )
    }

    var addition: PantryAddition {
        PantryAddition(name: name, amount: amount, unit: unit, area: area, useBy: useBy, keepDays: keepsDays, source: .receipt)
    }
}

struct ReceiptScanResult {
    enum Source: Equatable { case cloud, onDevice, rules }

    var candidates: [ReceiptCandidate]
    var source: Source
    /// Shown once when the cloud was skipped (quota, offline).
    var notice: String?
}

enum ReceiptIngest {

    typealias CloudParser = ([String]) async throws -> [ReceiptItem]
    typealias DeviceParser = ([String]) async throws -> [ReceiptCandidate]

    static func run(lines: [String], cloud: CloudParser?, onDevice: DeviceParser?) async -> ReceiptScanResult {
        var notice: String?
        if let cloud {
            do {
                let items = try await cloud(lines)
                return ReceiptScanResult(candidates: items.map(ReceiptCandidate.init), source: .cloud, notice: nil)
            } catch {
                print("⚠️ Receipt via MealOS Cloud failed: \(error.localizedDescription) — reading it on the device.")
                if let apiError = error as? MealOSAPIError, apiError.isQuotaExceeded || apiError.isConnectivityProblem {
                    notice = AIService.fallbackNotice(for: apiError, did: "Read on this device.")
                }
            }
        }
        if let onDevice {
            do {
                let candidates = try await onDevice(lines)
                if !candidates.isEmpty {
                    return ReceiptScanResult(candidates: candidates, source: .onDevice, notice: notice)
                }
            } catch {
                print("⚠️ On-device receipt parsing failed: \(error.localizedDescription) — using rules.")
            }
        }
        return ReceiptScanResult(candidates: ReceiptTextParser.parse(lines: lines), source: .rules, notice: notice)
    }
}

// MARK: - Rules parser

/// Reads "name [size] price" receipt lines (Migros, Coop, Denner, Aldi, Lidl, Rewe…) without
/// any model. Count lines ("2 x 1.40") and weight lines ("0,834 kg x 1,99 EUR/kg") are folded
/// into the product above; names can't be translated and keep the receipt's language.
nonisolated enum ReceiptTextParser {

    static func parse(lines rawLines: [String]) -> [ReceiptCandidate] {
        let lines = rawLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var result: [ReceiptCandidate] = []
        // Index into `result` of the last product, for the count/weight lines below it.
        var last: Int?

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()

            if let weight = weightLine(lower) {
                if let last { result[last].amount = weight; result[last].unit = .kg; result[last].sourceLine += " / " + line }
                continue
            }
            if let count = countLine(lower) {
                if let last { result[last].amount *= Double(count); result[last].sourceLine += " / " + line }
                continue
            }
            guard lower.rangeOfCharacter(from: .letters) != nil, !isNoise(lower) else {
                if !isPriceOnly(lower) { last = nil }
                continue
            }

            var (text, price, hadUnitPrice) = splitPrice(line)
            if price == nil {
                // OCR split the price into its own line.
                guard index + 1 < lines.count, isPriceOnly(lines[index + 1].lowercased()) else {
                    last = nil
                    continue
                }
                price = parseNumber(lines[index + 1].components(separatedBy: .whitespaces).first ?? "")
            }

            var quantity = 1.0
            if let inline = inlineCount(&text, afterUnitPrice: hadUnitPrice) { quantity = Double(inline) }

            let (size, cleaned) = extractSize(text)
            let name = cleanName(cleaned)
            guard !name.isEmpty else { last = nil; continue }

            let isDiscount = (price ?? 0) < 0
            let isFood = !isDiscount && !isNonFood(lower)
            let category = PantryExpiry.guessCategory(name)
            let candidate = ReceiptCandidate(
                name: name,
                amount: (size?.amount ?? 1) * quantity,
                unit: size?.unit ?? .piece,
                area: PantryExpiry.defaultArea(for: category),
                isFood: isFood,
                sourceLine: line
            )
            result.append(candidate)
            last = isFood ? result.count - 1 : nil
        }
        return result
    }

    // MARK: Lines

    private static let pricePattern = /(-?\d{1,4}[.,]\d{2})(?:\s*-)?(?:\s+[A-Z0-9*]{1,2})?\s*$/

    /// "1.95", "-0.50", "1,09 A", "3.90 1".
    static func isPriceOnly(_ lower: String) -> Bool {
        lower.wholeMatch(of: /\s*(chf|eur|€|fr\.?)?\s*-?\d{1,4}[.,]\d{2}(\s*-)?(\s+[a-z0-9*]{1,2})?\s*/) != nil
    }

    private static func splitPrice(_ line: String) -> (String, Double?, Bool) {
        guard let match = line.firstMatch(of: pricePattern) else { return (line, nil, false) }
        var text = String(line[..<match.range.lowerBound])
        var price = parseNumber(String(match.1))
        if line[match.range].contains("-") && (price ?? 0) > 0 { price = -(price ?? 0) }
        // Coop prints "qty  unit price  total": drop the unit price too.
        var hadUnitPrice = false
        if let second = text.firstMatch(of: /\s(\d{1,4}[.,]\d{2})\s*$/) {
            text = String(text[..<second.range.lowerBound])
            hadUnitPrice = true
        }
        return (text.trimmingCharacters(in: .whitespaces), price, hadUnitPrice)
    }

    /// "2 x 1.40", "2x", "3 X 0.95 2.85".
    private static func countLine(_ lower: String) -> Int? {
        guard let match = lower.wholeMatch(of: /\s*(\d{1,2})\s*[x×*]\s*(\d{1,4}[.,]\d{2})?(\s+-?\d{1,4}[.,]\d{2})?(\s+[a-z0-9*]{1,2})?\s*/),
              let count = Int(match.1), count > 1 else { return nil }
        return count
    }

    /// "0,834 kg x 1,99 eur/kg", "0.512 kg à 24.50/kg".
    private static func weightLine(_ lower: String) -> Double? {
        guard let match = lower.firstMatch(of: /^\s*(\d{1,3}[.,]\d{1,3})\s*kg\s*(x|×|\*|à|a|@)/) else { return nil }
        return parseNumber(String(match.1))
    }

    /// "Banane 2 x 0.65" / "Joghurt 3x 0.80": the count before the unit price.
    private static func inlineCount(_ text: inout String, afterUnitPrice: Bool) -> Int? {
        if let match = text.firstMatch(of: /\s(\d{1,2})\s*[x×]\s*(\d{1,4}[.,]\d{2})?\s*$/), let n = Int(match.1), n > 0 {
            text = String(text[..<match.range.lowerBound])
            return n
        }
        // Coop: "Bio Vollmilch 1l 2" once both prices were stripped.
        if afterUnitPrice, let match = text.firstMatch(of: /\s(\d{1,2})\s*$/), let n = Int(match.1), n > 0 {
            text = String(text[..<match.range.lowerBound])
            return n
        }
        return nil
    }

    // MARK: Size and name

    private static func extractSize(_ text: String) -> ((amount: Double, unit: Unit)?, String) {
        // "4x125g", "6 x 1.5l"
        if let match = text.firstMatch(of: /(?i)(\d{1,2})\s*[x×]\s*(\d+(?:[.,]\d+)?)\s*(kg|g|gr|mg|l|lt|dl|cl|ml)\b/),
           let count = Double(String(match.1)), let each = parseNumber(String(match.2)),
           let unit = sizeUnit(String(match.3)) {
            return ((count * each * unit.factor, unit.unit), text.replacingCharacters(in: match.range, with: " "))
        }
        if let match = text.firstMatch(of: /(?i)(\d+(?:[.,]\d+)?)\s*(kg|g|gr|mg|l|lt|dl|cl|ml|stk|stück|st|pcs|er)\b\.?/),
           let value = parseNumber(String(match.1)), let unit = sizeUnit(String(match.2)) {
            return ((value * unit.factor, unit.unit), text.replacingCharacters(in: match.range, with: " "))
        }
        return (nil, text)
    }

    private static func sizeUnit(_ raw: String) -> (unit: Unit, factor: Double)? {
        switch raw.lowercased() {
        case "kg": return (.kg, 1)
        case "g", "gr": return (.g, 1)
        case "mg": return (.mg, 1)
        case "l", "lt": return (.l, 1)
        case "dl": return (.dl, 1)
        case "cl": return (.ml, 10)
        case "ml": return (.ml, 1)
        case "stk", "stück", "st", "pcs", "er": return (.piece, 1)
        default: return nil
        }
    }

    private static let brandPrefixes = [
        "m-budget", "m-classic", "migros bio", "migros", "m-bio", "coop", "naturaplan", "prix garantie",
        "qualité & prix", "qualite & prix", "betty bossi", "fine food", "karma", "anna's best", "annas best",
        "aha!", "denner", "ja!", "gut & günstig", "rewe", "edeka", "k-classic", "milbona", "aldi", "lidl",
        "bio", "terrasuisse", "heidi", "délifit", "delifit", "excellence", "sélection", "selection",
    ]

    private static func cleanName(_ text: String) -> String {
        var name = text.lowercased()
            .replacingOccurrences(of: #"\d+([.,]\d+)?\s*%"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\b\d+([.,]\d+)?\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[*#/]"#, with: " ", options: .regularExpression)
        var stripped = true
        while stripped {
            stripped = false
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: " -.,:"))
            for brand in brandPrefixes where name.hasPrefix(brand + " ") {
                name = String(name.dropFirst(brand.count))
                stripped = true
            }
        }
        return name
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -.,:"))
    }

    // MARK: Classification

    private static func words(_ lower: String) -> [String] {
        lower.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    /// Store header, totals, payment, VAT and footer lines.
    private static func isNoise(_ lower: String) -> Bool {
        let tokens = words(lower)
        if tokens.contains(where: noiseWords.contains) { return true }
        if noisePhrases.contains(where: lower.contains) { return true }
        // Dates and times: "21.12.26 18:04".
        return lower.firstMatch(of: /\d{1,2}[.\/]\d{1,2}[.\/]\d{2,4}|\d{1,2}:\d{2}/) != nil
    }

    private static let noiseWords: Set<String> = [
        "total", "totál", "summe", "zwischensumme", "subtotal", "gesamt", "bar", "karte", "kreditkarte",
        "rückgeld", "retour", "mwst", "tva", "iva", "ust", "steuer", "cumulus", "supercard", "punkte",
        "datum", "uhrzeit", "kasse", "filiale", "beleg", "quittung", "danke", "merci", "grazie", "twint",
        "visa", "mastercard", "maestro", "girocard", "postfinance", "betrag", "saldo", "kassierer",
        "kassiererin", "genossenschaft", "kunde", "kundin", "trx", "terminal", "netto", "brutto", "chf", "eur",
        "artikel", "anzahl", "uid", "tel", "www", "einkauf", "zahlung", "bezahlt", "gegeben", "rundung",
    ]

    private static let noisePhrases = ["zu zahlen", "bon-nr", "bon nr", "che-", "vielen dank", "pronto"]

    private static let nonFoodStems = [
        "tragtasche", "papiertasche", "tüte", "tragsack", "kehrichtsack", "depot", "pfand", "leergut", "rabatt", "aktion", "reduktion",
        "gutschein", "coupon", "rückgabe", "batterie", "waschmittel", "shampoo", "zahnpasta", "zahnbürste",
        "toilettenpapier", "haushaltpapier", "taschentücher", "kosmetik", "zeitung", "blumenstrauss", "kerze",
        "abfallsack", "gebühr", "spülmittel", "deodorant", "duschgel", "windeln", "katzenfutter", "hundefutter",
    ]

    private static func isNonFood(_ lower: String) -> Bool {
        let tokens = words(lower)
        return nonFoodStems.contains { stem in tokens.contains { $0.hasPrefix(stem) || $0.hasSuffix(stem) } }
    }

    private static func parseNumber(_ raw: String) -> Double? {
        Double(raw.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }
}
