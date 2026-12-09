import Foundation
import UIKit

enum GeminiContactError: LocalizedError {
    case missingAPIKey
    case invalidURL
    case emptyInput
    case httpError(statusCode: Int, message: String)
    case emptyAIResponse
    case invalidJSONResponse(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Google Gemini API key is not configured."
        case .invalidURL:
            return "Invalid Gemini API URL."
        case .emptyInput:
            return "No image or text was provided for Gemini analysis."
        case .httpError(let statusCode, let message):
            return "Gemini API error (\(statusCode)): \(message)"
        case .emptyAIResponse:
            return "Gemini returned an empty response."
        case .invalidJSONResponse(let detail):
            return "Could not parse Gemini response: \(detail)"
        }
    }
}

final class GeminiContactService {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Public API

    func extractContacts(
        images: [UIImage],
        recognizedLines: [RecognizedTextLine],
        apiKey: String,
        model: String,
        sendImages: Bool
    ) async throws -> ScannedDocumentResult {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw GeminiContactError.missingAPIKey
        }

        let rawLines = recognizedLines.map(\.text)
        let rawText = rawLines.joined(separator: "\n")
        guard !images.isEmpty || !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GeminiContactError.emptyInput
        }

        var parts: [[String: Any]] = [
            ["text": buildExtractionPrompt(ocrText: rawText)]
        ]

        if sendImages {
            for image in images.prefix(2) {
                if let base64JPEG = encodeImageToBase64JPEG(image, maxDimension: 1500, quality: 0.72) {
                    parts.append([
                        "inline_data": [
                            "mime_type": "image/jpeg",
                            "data": base64JPEG
                        ]
                    ])
                }
            }
        }

        let payload: [String: Any] = [
            "contents": [
                [
                    "role": "user",
                    "parts": parts
                ]
            ],
            "generationConfig": [
                "temperature": 0.1,
                "responseMimeType": "application/json"
            ]
        ]

        let responseText = try await performGenerateContentWithFallback(
            payload: payload,
            apiKey: trimmedKey,
            preferredModel: model
        )

        let decoded = try decodePayloadJSON(from: responseText.text)
        return buildScannedResult(
            from: decoded,
            rawText: rawText,
            lines: rawLines,
            usedModel: responseText.usedModel
        )
    }

    func testConnection(apiKey: String, model: String) async throws -> String {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw GeminiContactError.missingAPIKey
        }

        let payload: [String: Any] = [
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        ["text": "Reply with valid JSON: {\"status\":\"ok\"}"]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.0,
                "maxOutputTokens": 32,
                "responseMimeType": "application/json"
            ]
        ]

        let result = try await performGenerateContent(payload: payload, apiKey: trimmedKey, model: model)
        return "Connected to \(result.usedModel)"
    }

    func fetchAvailableModels(apiKey: String) async throws -> [String] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw GeminiContactError.missingAPIKey
        }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models") else {
            throw GeminiContactError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")

        let (data, response) = try await session.data(for: request)
        try validateHTTPResponse(response, data: data)

        let listResponse = try JSONDecoder().decode(GeminiModelsListResponse.self, from: data)
        let filtered = listResponse.models
            .filter { model in
                let supportsGen = model.supportedGenerationMethods?.contains("generateContent") ?? true
                return supportsGen && model.name.contains("gemini")
            }
            .map { $0.name.replacingOccurrences(of: "models/", with: "") }
            .sorted()

        return filtered.isEmpty ? GeminiConfigStore.defaultModels : filtered
    }

    // MARK: - Networking

    private func performGenerateContentWithFallback(
        payload: [String: Any],
        apiKey: String,
        preferredModel: String
    ) async throws -> (text: String, usedModel: String) {
        let cleanPreferred = preferredModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let primaryModel = cleanPreferred.isEmpty ? "gemini-2.5-flash" : cleanPreferred

        do {
            return try await performGenerateContent(payload: payload, apiKey: apiKey, model: primaryModel)
        } catch let GeminiContactError.httpError(statusCode, _) where statusCode == 404 && primaryModel != "gemini-2.0-flash" {
            return try await performGenerateContent(payload: payload, apiKey: apiKey, model: "gemini-2.0-flash")
        }
    }

    private func performGenerateContent(
        payload: [String: Any],
        apiKey: String,
        model: String
    ) async throws -> (text: String, usedModel: String) {
        let sanitizedModel = model.replacingOccurrences(of: "models/", with: "")
        guard let encodedModel = sanitizedModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent") else {
            throw GeminiContactError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        try validateHTTPResponse(response, data: data)

        let decoded = try JSONDecoder().decode(GeminiGenerateResponse.self, from: data)
        let text = decoded.candidates?
            .first?
            .content?
            .parts?
            .compactMap(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !text.isEmpty else {
            throw GeminiContactError.emptyAIResponse
        }
        return (text, sanitizedModel)
    }

    private func validateHTTPResponse(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            if let errorEnvelope = try? JSONDecoder().decode(GeminiErrorEnvelope.self, from: data),
               let message = errorEnvelope.error?.message, !message.isEmpty {
                throw GeminiContactError.httpError(statusCode: http.statusCode, message: message)
            }
            let raw = String(data: data, encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw GeminiContactError.httpError(statusCode: http.statusCode, message: raw)
        }
    }

    // MARK: - Prompt & JSON Mapping

    private func buildExtractionPrompt(ocrText: String) -> String {
        let trimmedOCR = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        let ocrSection = trimmedOCR.isEmpty
            ? "(No OCR text available; read directly from the image.)"
            : trimmedOCR

        return """
        You are an expert document and business card contact extraction AI.
        Analyze the attached document image(s) and OCR text carefully, and extract EVERY real contact found.

        Rules you MUST follow strictly:
        1. Find ALL distinct contacts in the document (e.g., on a business card: 1 contact; on an invoice/bill: extract both Seller/Company and Buyer/Party if their contact details exist; on a contact sheet/list: extract every contact).
        2. Real Person Name vs Company Name:
           - "companyName": The real business, firm, shop, or organization name (e.g., "Patel Textiles Pvt Ltd"). NEVER put document headers like "TAX INVOICE", "BILL OF SUPPLY", "ORIGINAL FOR RECIPIENT", "QUOTATION", "CASH MEMO", or taglines here. Leave "" if none.
           - "personName": The real human person's full name (e.g., "Anil Suthar", "Ramesh Patel"). NEVER put job designations ("Director", "Proprietor", "Manager"), company names, or invoice terms here. Leave "" if none.
           - "role": The person's designation or party role in the document (e.g., "Director", "Proprietor", "Seller", "Buyer / Bill To"). Leave "" if unclear.
        3. Valid Contact Phone Numbers ONLY vs Ignored Numbers:
           - Put ONLY real callable/WhatsApp phone numbers (Mobile, WhatsApp, Office, Work, Home, Main) into each contact's "phones" array.
           - NEVER include invoice numbers, bill numbers, order IDs, GSTIN, PAN, bank account numbers, IFSC codes, cheque numbers, HSN/SAC codes, barcodes, dates, amounts/prices, fax numbers, or standalone pin/postal codes as contact phone numbers.
           - Instead, list ALL such non-contact numbers found in the document in "ignoredNumbers" with a clear short "reason" describing what each number is (e.g. "Invoice Number", "GSTIN / Tax ID", "Bank Account Number", "Pin Code", "Order ID", "Fax Number", "Amount").
        4. Relative Address:
           - For each contact, set "address" to the exact physical/office/billing address that belongs specifically to THAT company/person in the document. Do not mix Seller's address with Buyer's address.
        5. Emails:
           - Extract all valid email addresses belonging to each contact.
        6. Output valid JSON ONLY matching this exact schema:
        {
          "summary": "Brief 1-line summary of document type and contacts found",
          "contacts": [
            {
              "companyName": "",
              "personName": "",
              "role": "",
              "phones": [
                { "number": "", "label": "Mobile" }
              ],
              "emails": [
                { "email": "", "label": "Work" }
              ],
              "address": "",
              "confidence": 0.95
            }
          ],
          "ignoredNumbers": [
            { "value": "", "reason": "", "sourceLine": "" }
          ]
        }

        OCR Text:
        \(ocrSection)
        """
    }

    private func decodePayloadJSON(from rawText: String) throws -> GeminiExtractionPayload {
        var cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let firstNewline = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: firstNewline)...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let start = cleaned.firstIndex(of: "{"),
           let end = cleaned.lastIndex(of: "}"),
           start <= end {
            cleaned = String(cleaned[start...end])
        }

        guard let data = cleaned.data(using: .utf8) else {
            throw GeminiContactError.invalidJSONResponse("Non-UTF8 output")
        }

        do {
            return try JSONDecoder().decode(GeminiExtractionPayload.self, from: data)
        } catch {
            throw GeminiContactError.invalidJSONResponse(error.localizedDescription)
        }
    }

    private func buildScannedResult(
        from payload: GeminiExtractionPayload,
        rawText: String,
        lines: [String],
        usedModel: String
    ) -> ScannedDocumentResult {
        var candidates: [DetectedContactCandidate] = []
        var allSuggestions: [FieldSuggestion] = []

        for item in payload.contacts {
            let company = item.companyName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let person = item.personName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let role = item.role?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let address = item.address?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let conf = min(1.0, max(0.5, item.confidence ?? 0.92))

            var phoneEntries: [LabeledEntry] = []
            var seenPhoneDigits = Set<String>()
            for phoneItem in item.phones ?? [] {
                let number = phoneItem.number.trimmingCharacters(in: .whitespacesAndNewlines)
                let digits = ContactsService.lastTenDigits(number)
                guard digits.count >= 10 else { continue }
                if seenPhoneDigits.contains(digits) { continue }
                seenPhoneDigits.insert(digits)

                let label = normalizedPhoneLabel(phoneItem.label, index: phoneEntries.count)
                phoneEntries.append(LabeledEntry(label: label, value: number, isSelected: true))
                allSuggestions.append(FieldSuggestion(category: .phone, value: number, confidence: conf, sourceLine: "Gemini AI"))
            }

            var emailEntries: [LabeledEntry] = []
            var seenEmails = Set<String>()
            for emailItem in item.emails ?? [] {
                let email = emailItem.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard email.contains("@"), email.contains(".") else { continue }
                if seenEmails.contains(email) { continue }
                seenEmails.insert(email)

                let label = (emailItem.label?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Work"
                emailEntries.append(LabeledEntry(label: label, value: email, isSelected: true))
                allSuggestions.append(FieldSuggestion(category: .email, value: email, confidence: conf, sourceLine: "Gemini AI"))
            }

            if !company.isEmpty {
                allSuggestions.append(FieldSuggestion(category: .partyName, value: company, confidence: conf, sourceLine: "Gemini AI"))
            }
            if !person.isEmpty {
                allSuggestions.append(FieldSuggestion(category: .contactName, value: person, confidence: conf, sourceLine: "Gemini AI"))
            }
            if !address.isEmpty {
                allSuggestions.append(FieldSuggestion(category: .address, value: address, confidence: conf, sourceLine: "Gemini AI"))
            }

            let draft = ContactDraft(
                partyName: company,
                contactName: person,
                phones: phoneEntries,
                emails: emailEntries,
                address: address
            )

            if draft.hasMinimumSavableData {
                let summaryParts = [
                    role.isEmpty ? nil : role,
                    address.isEmpty ? nil : "With relative address"
                ].compactMap { $0 }
                candidates.append(
                    DetectedContactCandidate(
                        draft: draft,
                        role: role,
                        summary: summaryParts.joined(separator: " • "),
                        confidence: conf
                    )
                )
            }
        }

        let ignored = (payload.ignoredNumbers ?? []).compactMap { item -> IgnoredNumberInfo? in
            let val = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = item.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !val.isEmpty else { return nil }
            return IgnoredNumberInfo(
                value: val,
                reason: reason.isEmpty ? "Non-contact number" : reason,
                sourceLine: item.sourceLine ?? ""
            )
        }

        // Also include regex-based suggestions as secondary chips from raw lines if useful
        let offlineBackup = SmartContactParser().parse(lines: lines)
        for fallbackSuggestion in offlineBackup.suggestions {
            let exists = allSuggestions.contains { existing in
                existing.category == fallbackSuggestion.category
                    && existing.value.caseInsensitiveCompare(fallbackSuggestion.value) == .orderedSame
            }
            if !exists {
                allSuggestions.append(fallbackSuggestion)
            }
        }

        let summaryText = (payload.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let finalSummary: String
        if !summaryText.isEmpty {
            finalSummary = summaryText
        } else if candidates.isEmpty {
            finalSummary = "Gemini AI checked the document but found no contact fields."
        } else if candidates.count == 1 {
            finalSummary = "Gemini AI found 1 contact."
        } else {
            finalSummary = "Gemini AI found \(candidates.count) contacts."
        }

        return ScannedDocumentResult(
            rawText: rawText,
            lines: lines,
            suggestions: allSuggestions,
            initialDraft: candidates.first?.draft ?? ContactDraft(),
            detectedContacts: candidates,
            ignoredNumbers: ignored,
            extractionEngine: .geminiAI(model: usedModel),
            documentSummary: finalSummary
        )
    }

    private func normalizedPhoneLabel(_ raw: String?, index: Int) -> String {
        let lower = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("whatsapp") { return "WhatsApp" }
        if lower.contains("office") { return "Office" }
        if lower.contains("work") { return "Work" }
        if lower.contains("home") { return "Home" }
        if lower.contains("main") { return "Main" }
        if lower.contains("mobile") { return "Mobile" }
        return index == 0 ? "Mobile" : "Work"
    }

    private func encodeImageToBase64JPEG(_ image: UIImage, maxDimension: CGFloat, quality: CGFloat) -> String? {
        let size = image.size
        let longest = max(size.width, size.height)
        let targetImage: UIImage
        if longest > maxDimension && longest > 0 {
            let scale = maxDimension / longest
            let newSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            targetImage = UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            targetImage = image
        }
        return targetImage.jpegData(compressionQuality: quality)?.base64EncodedString()
    }
}

// MARK: - Gemini REST Codable Models

private struct GeminiGenerateResponse: Decodable {
    let candidates: [GeminiCandidate]?
}

private struct GeminiCandidate: Decodable {
    let content: GeminiContent?
}

private struct GeminiContent: Decodable {
    let parts: [GeminiPart]?
}

private struct GeminiPart: Decodable {
    let text: String?
}

private struct GeminiErrorEnvelope: Decodable {
    let error: GeminiAPIErrorDetail?
}

private struct GeminiAPIErrorDetail: Decodable {
    let message: String?
}

private struct GeminiModelsListResponse: Decodable {
    let models: [GeminiModelDescriptor]
}

private struct GeminiModelDescriptor: Decodable {
    let name: String
    let supportedGenerationMethods: [String]?
}

private struct GeminiExtractionPayload: Decodable {
    let summary: String?
    let contacts: [GeminiContactItem]
    let ignoredNumbers: [GeminiIgnoredNumberItem]?
}

private struct GeminiContactItem: Decodable {
    let companyName: String?
    let personName: String?
    let role: String?
    let phones: [GeminiPhoneItem]?
    let emails: [GeminiEmailItem]?
    let address: String?
    let confidence: Double?
}

private struct GeminiPhoneItem: Decodable {
    let number: String
    let label: String?
}

private struct GeminiEmailItem: Decodable {
    let email: String
    let label: String?
}

private struct GeminiIgnoredNumberItem: Decodable {
    let value: String
    let reason: String
    let sourceLine: String?
}
