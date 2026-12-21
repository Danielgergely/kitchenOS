import SwiftUI

class AIService {
    static let shared = AIService()
    let unitList = Unit.allCases.map { $0.rawValue }.joined(separator: ", ")
    let foodTypeList = FoodType.allCases.map { $0.rawValue }.joined(
        separator: ", "
    )

    /// Set when MealOS Cloud was skipped (quota used up, unreachable) and the result came
    /// from the device instead. The UI shows it once via `takeCloudNotice()`.
    private(set) var cloudNotice: String?

    func takeCloudNotice() -> String? {
        defer { cloudNotice = nil }
        return cloudNotice
    }

    /// The prompt for Ollama; MealOS Cloud builds its own on the server.
    func getRecipeExtractionAIPrompt(extractFromText: String, tagList: String) -> String {
        let language = RecipeLanguage.current.resolvedLanguageName
        return """
        You are a recipe extraction assistant.
        Extract the recipe from \(extractFromText).

        LANGUAGE: Output ALL text — title, summary, instructions, and every ingredient
        name — in \(language). If the source recipe is written in another language,
        translate it into \(language). Be consistent: never mix languages within the result.

        Return a JSON object with the following keys:
        - title (String)
        - summary (String, a short 1-2 sentence description)
        - instructions (String, formatted step-by-step with line breaks)
        - prepTime (Int, minutes only)
        - cookTime (Int, minutes only)
        - type (String, choose exactly one from this list: \(foodTypeList))
        - tags (Array of Strings, select relevant tags ONLY from this list: \(tagList))
        - ingredients (Array of objects with 'name' (String), 'amount' (Double), 'unit' (String, choose exactly one from this list: \(unitList)))
        - imageUrl (String, the absolute URL of the main recipe image found in the HTML. Look for og:image meta tags or main article images. Return null if none found.)
        """
    }

    func extractRecipeFromImage(from image: UIImage, availableTags: [String] = []) async throws -> ExtractedRecipe {
        cloudNotice = nil
        switch AIProvider.current {
        case .automatic:
            return try await extractOnDevice(image: image, availableTags: availableTags, allowsCloud: true)
        case .local:
            return try await extractLocally(image: image, availableTags: availableTags)
        case .gemini:
            return try await cloudFirst(
                { try await self.extractInCloud(image: image, ocrText: nil, availableTags: availableTags) },
                fallback: { try await self.extractOnDevice(image: image, availableTags: availableTags, allowsCloud: false) }
            )
        }
    }

    private static let maxPageBytes = 5_000_000

    /// Decodes with the response's charset (or a <meta> charset), then UTF-8, then Windows-1252.
    private static func decodeHTML(_ data: Data, response: HTTPURLResponse) -> String? {
        var encoding: String.Encoding?
        if let name = response.textEncodingName {
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != kCFStringEncodingInvalidId {
                encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            }
        }
        if let encoding, let text = String(data: data, encoding: encoding) { return text }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
    }

    func extractRecipeFromURL(from url: URL, availableTags: [String] = []) async throws -> ExtractedRecipe {
        cloudNotice = nil
        // Fetch raw HTML
        var pageRequest = URLRequest(url: url)
        pageRequest.timeoutInterval = 20
        let (stream, response) = try await URLSession.shared.bytes(for: pageRequest)
        
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw NSError(
                domain: "AI Service",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to load website. It might be blocked or offline."]
            )
        }
        
        var data = Data()
        for try await byte in stream {
            data.append(byte)
            if data.count > Self.maxPageBytes {
                throw NSError(
                    domain: "AI Service",
                    code: -6,
                    userInfo: [NSLocalizedDescriptionKey: "That page is too large to import."]
                )
            }
        }

        guard let htmlContent = Self.decodeHTML(data, response: httpResponse) else {
            throw NSError(
                domain: "AI Service",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "Failed to read website content."]
            )
        }

        // Primary path: parse embedded schema.org JSON-LD. Free, instant, on-device,
        // works without any API call. Most recipe sites provide it.
        // Detached so regexing a whole page never blocks the main actor.
        let structuredResult = await Task.detached(priority: .userInitiated) {
            RecipeJSONLDExtractor.extract(fromHTML: htmlContent)
        }.value

        if let structured = structuredResult {
            print("✅ Extracted recipe from schema.org JSON-LD — no API call needed.")
            return structured
        }

        // Fallback: the page has no structured data, so use a model.
        print("ℹ️ No JSON-LD found — falling back to AI extraction.")
        // Local models' context can't take a whole raw page; send its text.
        let pageText = await Task.detached(priority: .userInitiated) {
            WebPageText.readableText(fromHTML: htmlContent)
        }.value
        let viaCloud = { () async throws -> ExtractedRecipe in
            let cloudText: String
            if htmlContent.count <= RecipeExtractRequest.maxTextCharacters {
                cloudText = htmlContent
            } else {
                cloudText = await Task.detached(priority: .userInitiated) {
                    WebPageText.readableText(fromHTML: htmlContent, limit: RecipeExtractRequest.maxTextCharacters)
                }.value
            }
            return try await self.extractInCloud(source: .url, text: cloudText, availableTags: availableTags)
        }
        switch AIProvider.current {
        case .automatic:
            return try await extractOnDevice(pageText: pageText, availableTags: availableTags, viaCloud: viaCloud)
        case .local:
            return try await extractLocally(pageText: pageText, availableTags: availableTags)
        case .gemini:
            return try await cloudFirst(
                viaCloud,
                fallback: { try await self.extractOnDevice(pageText: pageText, availableTags: availableTags, viaCloud: nil) }
            )
        }
    }

    /// Plain text pasted in or read from a file — e.g. an Apple Notes recipe.
    func extractRecipeFromText(_ text: String, availableTags: [String] = []) async throws -> ExtractedRecipe {
        cloudNotice = nil
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw NSError(
                domain: "AIService",
                code: -5,
                userInfo: [NSLocalizedDescriptionKey: "There's no text to import."]
            )
        }
        let viaCloud = { try await self.extractInCloud(source: .text, text: text, availableTags: availableTags) }
        func onDevice(_ viaCloud: (() async throws -> ExtractedRecipe)?) async throws -> ExtractedRecipe {
            try await extractOnDevice(
                text: text,
                lines: text.components(separatedBy: .newlines),
                availableTags: availableTags,
                viaMac: { try await self.extractLocally(noteText: text, availableTags: availableTags) },
                viaCloud: viaCloud
            )
        }
        switch AIProvider.current {
        case .automatic:
            return try await onDevice(viaCloud)
        case .local:
            return try await extractLocally(noteText: text, availableTags: availableTags)
        case .gemini:
            return try await cloudFirst(viaCloud, fallback: { try await onDevice(nil) })
        }
    }

    // MARK: - Automatic (on device first)

    /// The best option this device has: Apple's on-device model, then the Mac if one
    /// is set up, then MealOS Cloud (monthly quota), then plain rules — which always
    /// work, offline.
    private func extractOnDevice(image: UIImage, availableTags: [String], allowsCloud: Bool) async throws -> ExtractedRecipe {
        let lines = try await TextRecognizer.lines(in: image)
        let text = lines.joined(separator: "\n")
        return try await extractOnDevice(
            text: text,
            lines: lines,
            availableTags: availableTags,
            viaMac: { try await self.extractLocally(image: image, availableTags: availableTags) },
            viaCloud: allowsCloud
                ? { try await self.extractInCloud(image: image, ocrText: text, availableTags: availableTags) }
                : nil
        )
    }

    private func extractOnDevice(
        pageText: String,
        availableTags: [String],
        viaCloud: (() async throws -> ExtractedRecipe)?
    ) async throws -> ExtractedRecipe {
        let lines = pageText.components(separatedBy: "\n").filter { !$0.hasPrefix("og:image:") }
        var recipe = try await extractOnDevice(
            text: lines.joined(separator: "\n"),
            lines: lines,
            availableTags: availableTags,
            viaMac: { try await self.extractLocally(pageText: pageText, availableTags: availableTags) },
            viaCloud: viaCloud
        )
        if recipe.imageUrl == nil, let image = pageText.firstMatch(of: /^og:image: (.+)$/.anchorsMatchLineEndings()) {
            recipe = recipe.withImageURL(String(image.1))
        }
        return recipe
    }

    private func extractOnDevice(
        text: String,
        lines: [String],
        availableTags: [String],
        viaMac: () async throws -> ExtractedRecipe,
        viaCloud: (() async throws -> ExtractedRecipe)?
    ) async throws -> ExtractedRecipe {
        if OnDeviceModel.isAvailable {
            do {
                print("📱 Extracting with Apple's on-device model")
                return try await OnDeviceModel.extractRecipe(fromText: text, availableTags: availableTags)
            } catch {
                try Task.checkCancellation()
                print("⚠️ On-device model failed: \(error.localizedDescription) — trying the next option.")
            }
        }
        if OllamaSettings.isConfigured {
            do {
                return try await viaMac()
            } catch {
                try Task.checkCancellation()
                print("⚠️ Mac extraction failed: \(error.localizedDescription) — trying the next option.")
            }
        }
        if let viaCloud, MealOSAPIClient.isAvailable {
            do {
                return try await viaCloud()
            } catch {
                try Task.checkCancellation()
                print("⚠️ MealOS Cloud failed: \(error.localizedDescription) — falling back to rules.")
                if case .quotaExceeded? = error as? MealOSAPIError {
                    cloudNotice = Self.fallbackNotice(for: error, did: "Imported on this device.")
                }
            }
        }
        print("📝 Parsing the text with rules")
        return RecipeTextParser.parse(lines: lines)
    }

    // MARK: - MealOS Cloud

    /// The user picked MealOS Cloud: use it, but when the month's quota is used up or the
    /// Worker can't be reached, import on the device instead and say so.
    private func cloudFirst<T>(
        _ cloud: () async throws -> T,
        fallback: () async throws -> T,
        fallbackNote: String = "Imported on this device."
    ) async throws -> T {
        do {
            return try await cloud()
        } catch let error as MealOSAPIError {
            guard error.isQuotaExceeded || error.isConnectivityProblem else { throw error }
            print("⚠️ MealOS Cloud: \(error.localizedDescription) — using the device.")
            cloudNotice = Self.fallbackNotice(for: error, did: fallbackNote)
            return try await fallback()
        }
    }

    static func fallbackNotice(for error: Error, did: String) -> String {
        let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        return "\(reason) \(did)"
    }

    private func extractInCloud(source: RecipeExtractRequest.Source, text: String, availableTags: [String]) async throws -> ExtractedRecipe {
        print("☁️ Extracting with MealOS Cloud (\(source.rawValue))")
        return try await MealOSAPIClient.shared.extractRecipe(RecipeExtractRequest(
            source: source,
            text: String(text.prefix(RecipeExtractRequest.maxTextCharacters)),
            language: RecipeLanguage.current.resolvedLanguageName,
            availableTags: availableTags
        ))
    }

    private func extractInCloud(image: UIImage, ocrText: String?, availableTags: [String]) async throws -> ExtractedRecipe {
        guard let jpeg = image.optimizedForDatabase(maxDimension: 1600, compressionQuality: 0.85) else {
            throw NSError(
                domain: "AIService",
                code: -4,
                userInfo: [NSLocalizedDescriptionKey: "Couldn't prepare the photo for extraction."]
            )
        }
        print("☁️ Extracting with MealOS Cloud (photo)")
        return try await MealOSAPIClient.shared.extractRecipe(RecipeExtractRequest(
            source: .photo,
            text: ocrText,
            imageBase64: jpeg.base64EncodedString(),
            imageMimeType: "image/jpeg",
            language: RecipeLanguage.current.resolvedLanguageName,
            availableTags: availableTags
        ))
    }

    // MARK: - Local (Ollama)

    private func extractLocally(image: UIImage, availableTags: [String]) async throws -> ExtractedRecipe {
        // Large enough to keep small print legible, small enough to keep the
        // request (and the model's image tokens) modest.
        guard let jpeg = image.optimizedForDatabase(maxDimension: 1600, compressionQuality: 0.85) else {
            throw NSError(
                domain: "AIService",
                code: -4,
                userInfo: [NSLocalizedDescriptionKey: "Couldn't prepare the photo for extraction."]
            )
        }
        let prompt = getRecipeExtractionAIPrompt(extractFromText: "this image", tagList: tagListText(availableTags))
        return try await extractLocally(prompt: prompt, images: [jpeg], availableTags: availableTags, allowsImageURL: false)
    }

    private func extractLocally(pageText: String, availableTags: [String]) async throws -> ExtractedRecipe {
        let prompt = getRecipeExtractionAIPrompt(
            extractFromText: "the website text below (the og:image line, if present, is the main recipe image)",
            tagList: tagListText(availableTags)
        ) + "\n\nWEBSITE TEXT:\n" + pageText
        return try await extractLocally(prompt: prompt, availableTags: availableTags, allowsImageURL: true)
    }

    private func extractLocally(noteText: String, availableTags: [String]) async throws -> ExtractedRecipe {
        let prompt = getRecipeExtractionAIPrompt(
            extractFromText: "the recipe text below",
            tagList: tagListText(availableTags)
        ) + "\n\nRECIPE TEXT:\n" + noteText
        return try await extractLocally(prompt: prompt, availableTags: availableTags, allowsImageURL: false)
    }

    private func tagListText(_ tags: [String]) -> String {
        tags.isEmpty ? "None available" : tags.joined(separator: ", ")
    }

    private func extractLocally(prompt: String, images: [Data] = [], availableTags: [String], allowsImageURL: Bool) async throws -> ExtractedRecipe {
        let client = try OllamaClient.fromSettings()
        print("🖥️ Extracting with local model \(client.model) at \(client.baseURL)")
        let data = try await client.chatJSON(
            prompt: prompt,
            images: images,
            schema: recipeSchema(availableTags: availableTags, allowsImageURL: allowsImageURL)
        )
        return try JSONDecoder().decode(ExtractedRecipe.self, from: data)
    }

    /// JSON schema for ExtractedRecipe. Ollama constrains generation to it, so
    /// the type, units and tags can only be values the app understands. A photo
    /// has no image URL to report and models invent one if allowed, so the field
    /// is left out for photos (a `"null"`-only type makes Ollama generate forever).
    private func recipeSchema(availableTags: [String], allowsImageURL: Bool) -> [String: Any] {
        let string: [String: Any] = ["type": "string"]
        let integer: [String: Any] = ["type": "integer"]
        let tagItem: [String: Any] = availableTags.isEmpty ? string : ["type": "string", "enum": availableTags]
        let ingredient: [String: Any] = [
            "type": "object",
            "properties": [
                "name": string,
                "amount": ["type": "number"],
                "unit": ["type": "string", "enum": Unit.allCases.map { $0.rawValue }],
            ],
            "required": ["name", "amount", "unit"],
        ]
        var properties: [String: Any] = [
            "title": string,
            "summary": string,
            "instructions": string,
            "prepTime": integer,
            "cookTime": integer,
            "type": ["type": "string", "enum": FoodType.allCases.map { $0.rawValue }],
            "tags": ["type": "array", "items": tagItem],
            "ingredients": ["type": "array", "items": ingredient],
        ]
        var required = ["title", "summary", "instructions", "prepTime", "cookTime",
                        "type", "tags", "ingredients"]
        if allowsImageURL {
            properties["imageUrl"] = ["type": ["string", "null"]]
            required.append("imageUrl")
        }
        return ["type": "object", "properties": properties, "required": required]
    }

    /// JSON schema for exactly three recommendations whose IDs must come from the catalog.
    private func recommendationSchema(recipeIds: [String]) -> [String: Any] {
        [
            "type": "array",
            "minItems": 3,
            "maxItems": 3,
            "items": [
                "type": "object",
                "properties": [
                    "recipeId": ["type": "string", "enum": recipeIds],
                    "reason": ["type": "string"],
                ],
                "required": ["recipeId", "reason"],
            ],
        ]
    }
    
    func recommendFromLibrary(context: RecommendationContext, preferences: UserPreferences, upcomingMeals: [PlannedMeal], pastMeals: [PlannedMeal], availableRecipes allRecipes: [Recipe], household: HouseholdTaste = .empty) async throws -> [LibraryRecommendationResult] {
        cloudNotice = nil
        // The model never sees recipes the user can't eat, and its picks are re-checked below.
        let availableRecipes = DietaryFilter.safeRecipes(allRecipes, preferences: preferences)

        guard !availableRecipes.isEmpty else {
            throw NSError(
                domain: "AIService",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: allRecipes.isEmpty ? "No recipes in library." : "No recipes in your library match your allergies and diet."]
            )
        }
            
        // 1. Format Constraints
        let upcomingTitles = upcomingMeals.compactMap { $0.displayTitle }.joined(
            separator: ", "
        )
        let pastTitles = pastMeals.compactMap { $0.displayTitle }.joined(separator: ", ")
        let allergiesStr = preferences.allergies.isEmpty ? "None" : preferences.allergies.joined(
            separator: ", "
        )
        let dislikedStr = preferences.dislikedIngredients.isEmpty ? "None" : preferences.dislikedIngredients.joined(
            separator: ", "
        )
        let favoritesStr = preferences.favoriteIngredients.isEmpty ? "No specific favorites recorded" : preferences.favoriteIngredients.joined(
            separator: ", "
        )
        let tagsStr = preferences.favoriteTags.isEmpty ? "None" : preferences.favoriteTags.joined(
            separator: ", "
        )
            
        // Determine the max time: Use the context override, or fallback to preferences, or default to 60.
        let maxTime = context.timeOverride ?? preferences.maxPrepTimeMinutes ?? 60
        
        let householdHints = household.promptHints(
            titles: Dictionary(availableRecipes.map { (TasteRecipe.key(id: $0.id, title: $0.title), $0.title) },
                               uniquingKeysWith: { first, _ in first }))
        let catalogString = availableRecipes.map { r in
            let totalTime = r.prepTime.totalMinutes
            return "[\(r.id.uuidString)] \(r.title) (\(r.type.rawValue), \(totalTime)m): \(r.summary)"
        }.joined(separator: "\n")
            
        // 2. Build the Prompt
        let prompt = """
            You are an expert culinary assistant inside the iPad app MealOS.
            Select the THREE BEST recipe from the user's provided catalog that fits their current request and baseline preferences.
            
            USER BASELINE:
            - Skill Level: \(preferences.cookingSkillLevel.rawValue)
            - Diet: \(preferences.dietaryPreferences.rawValue)
            - Allergies: \(allergiesStr) (STRICT: DO NOT INCLUDE THESE)
            - Dislikes: \(dislikedStr)
            - Favorite Ingredients: \(favoritesStr)
            - Favorite Styles/Tags: \(tagsStr)
            \(preferences.targetDailyCalories != nil ? "- Target Daily Calories: \(preferences.targetDailyCalories!) kcal" : "")
            \(preferences.planLeftovers ? "- PREFERENCE: The user likes leftovers, so scale portions or suggest dishes that store well." : "")
            
            CURRENT REQUEST:
            - Meal Type: \(context.mealType.rawValue)
            - Max Total Time (Prep + Cook): \(maxTime) minutes
            \(context.vibe.isEmpty ? "" : "- Vibe/Style requested: \(context.vibe)")
            \(context.includedIngredients.isEmpty ? "" : "- MUST INCLUDE: \(context.includedIngredients)")
            
            CONTEXT:
            - UPCOMING MEALS (DO NOT RECOMMEND): \(upcomingTitles.isEmpty ? "None" : upcomingTitles)
            - RECENTLY EATEN: \(pastTitles.isEmpty ? "No history" : pastTitles)
            \(householdHints.map { "- \($0)" }.joined(separator: "\n"))
            
            CRITICAL INSTRUCTION: Analyze the "RECENTLY EATEN" list. Do not recommend a meal they just had a few days ago unless the "Must Include" specifically overrides it. Aim to provide variety while respecting their taste profile.
            
            USER'S RECIPE CATALOG:
            \(catalogString)
            
            Return a JSON ARRAY containing EXACTLY 3 objects matching this structure:
            [
              {
                "recipeId": "String, exact UUID from the catalog",
                "reason": "String, a 1-2 sentence appetizing explanation of why this fits perfectly"
              }
            ]            
            """
                    
        func ruleBasedPicks() -> [LibraryRecommendationResult] {
            RuleBasedRecommender.recommend(
                context: context,
                preferences: preferences,
                upcomingMeals: upcomingMeals,
                pastMeals: pastMeals,
                availableRecipes: availableRecipes,
                household: household
            )
        }
        let schema = recommendationSchema(recipeIds: availableRecipes.map { $0.id.uuidString })

        func viaMac() async throws -> [LibraryRecommendationResult] {
            let data = try await OllamaClient.fromSettings().chatJSON(prompt: prompt, schema: schema)
            return try JSONDecoder().decode([LibraryRecommendationResult].self, from: data)
        }
        func viaCloud() async throws -> [LibraryRecommendationResult] {
            print("☁️ Recommending with MealOS Cloud")
            return try await MealOSAPIClient.shared.recommend(RecommendRequest(
                context: .init(
                    mealType: context.mealType.rawValue,
                    timeOverride: context.timeOverride,
                    vibe: context.vibe,
                    includedIngredients: context.includedIngredients
                ),
                preferences: .init(
                    cookingSkillLevel: preferences.cookingSkillLevel.rawValue,
                    dietaryPreferences: preferences.dietaryPreferences.rawValue,
                    allergies: preferences.allergies,
                    dislikedIngredients: preferences.dislikedIngredients,
                    favoriteIngredients: preferences.favoriteIngredients,
                    favoriteTags: preferences.favoriteTags,
                    targetDailyCalories: preferences.targetDailyCalories,
                    planLeftovers: preferences.planLeftovers,
                    maxPrepTimeMinutes: preferences.maxPrepTimeMinutes
                ),
                upcomingMeals: upcomingMeals.map(\.displayTitle),
                pastMeals: pastMeals.map(\.displayTitle),
                recipes: availableRecipes.prefix(RecommendRequest.maxRecipes).map {
                    .init(id: $0.id.uuidString, title: $0.title, type: $0.type.rawValue,
                          totalMinutes: $0.prepTime.totalMinutes, summary: $0.summary)
                },
                householdHints: householdHints.isEmpty ? nil : householdHints
            ))
        }

        let picks: [LibraryRecommendationResult]
        switch AIProvider.current {
        case .automatic:
            // Apple's on-device model can't hold a whole recipe catalog in its context,
            // so: the Mac if one is set up, then MealOS Cloud, then plain rules.
            var found: [LibraryRecommendationResult]?
            if OllamaSettings.isConfigured {
                do {
                    found = try await viaMac()
                } catch {
                    try Task.checkCancellation()
                    print("⚠️ Mac recommendations failed: \(error.localizedDescription) — trying the next option.")
                }
            }
            if found == nil, MealOSAPIClient.isAvailable {
                do {
                    found = try await viaCloud()
                } catch {
                    try Task.checkCancellation()
                    print("⚠️ MealOS Cloud recommendations failed: \(error.localizedDescription) — falling back to rules.")
                    if case .quotaExceeded? = error as? MealOSAPIError {
                        cloudNotice = Self.fallbackNotice(for: error, did: "Suggestions below are from this device.")
                    }
                }
            }
            guard let found else { return ruleBasedPicks() }
            picks = found
        case .local:
            picks = try await viaMac()
        case .gemini:
            picks = try await cloudFirst(
                viaCloud,
                fallback: { ruleBasedPicks() },
                fallbackNote: "Suggestions below are from this device."
            )
        }

        let safePicks = DietaryFilter.filter(picks, recipes: availableRecipes, preferences: preferences)
        return safePicks.isEmpty ? ruleBasedPicks() : safePicks
    }
}
