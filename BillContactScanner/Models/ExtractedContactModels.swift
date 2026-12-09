import Foundation

enum SuggestionCategory: String, CaseIterable, Identifiable, Codable {
    case partyName = "Party Name"
    case contactName = "Contact Name"
    case phone = "Contact Number"
    case email = "Email Address"
    case address = "Address"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .partyName: return "building.2.fill"
        case .contactName: return "person.fill"
        case .phone: return "phone.fill"
        case .email: return "envelope.fill"
        case .address: return "mappin.and.ellipse"
        }
    }
}

struct FieldSuggestion: Identifiable, Hashable, Codable {
    let id: UUID
    let category: SuggestionCategory
    let value: String
    let confidence: Double
    let sourceLine: String

    init(
        id: UUID = UUID(),
        category: SuggestionCategory,
        value: String,
        confidence: Double = 0.8,
        sourceLine: String = ""
    ) {
        self.id = id
        self.category = category
        self.value = value
        self.confidence = confidence
        self.sourceLine = sourceLine
    }
}

struct LabeledEntry: Identifiable, Hashable, Codable {
    let id: UUID
    var label: String
    var value: String
    var isSelected: Bool

    init(id: UUID = UUID(), label: String, value: String, isSelected: Bool = true) {
        self.id = id
        self.label = label
        self.value = value
        self.isSelected = isSelected
    }
}

struct ContactDraft: Codable, Equatable, Hashable {
    var partyName: String = ""
    var contactName: String = ""
    var phones: [LabeledEntry] = []
    var emails: [LabeledEntry] = []
    var address: String = ""

    var displayPreviewName: String {
        let party = partyName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !party.isEmpty { return party }
        let person = contactName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !person.isEmpty { return person }
        return phones.first(where: \.isSelected)?.value ?? "New Contact"
    }

    var hasMinimumSavableData: Bool {
        let hasPartyOrName = !partyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !contactName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasPhone = phones.contains { $0.isSelected && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let hasEmail = emails.contains { $0.isSelected && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return hasPartyOrName || hasPhone || hasEmail
    }
}

struct IgnoredNumberInfo: Identifiable, Hashable, Codable {
    let id: UUID
    let value: String
    let reason: String
    let sourceLine: String

    init(id: UUID = UUID(), value: String, reason: String, sourceLine: String = "") {
        self.id = id
        self.value = value
        self.reason = reason
        self.sourceLine = sourceLine
    }
}

struct DetectedContactCandidate: Identifiable, Hashable, Codable {
    let id: UUID
    var draft: ContactDraft
    var role: String
    var summary: String
    var confidence: Double
    var isSaved: Bool

    init(
        id: UUID = UUID(),
        draft: ContactDraft,
        role: String = "",
        summary: String = "",
        confidence: Double = 0.85,
        isSaved: Bool = false
    ) {
        self.id = id
        self.draft = draft
        self.role = role
        self.summary = summary
        self.confidence = confidence
        self.isSaved = isSaved
    }

    var primaryDisplayTitle: String {
        let person = draft.contactName.trimmingCharacters(in: .whitespacesAndNewlines)
        let party = draft.partyName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !person.isEmpty && !party.isEmpty {
            return "\(person) • \(party)"
        }
        if !party.isEmpty { return party }
        if !person.isEmpty { return person }
        if let phone = draft.phones.first(where: \.isSelected)?.value, !phone.isEmpty {
            return phone
        }
        if let email = draft.emails.first(where: \.isSelected)?.value, !email.isEmpty {
            return email
        }
        return "Detected Contact"
    }
}

enum ExtractionEngine: Equatable, Codable {
    case geminiAI(model: String)
    case offlineParser(fallbackReason: String?)

    var badgeTitle: String {
        switch self {
        case .geminiAI:
            return "Gemini AI"
        case .offlineParser(let reason):
            return reason == nil ? "Offline OCR" : "Offline Fallback"
        }
    }

    var isGemini: Bool {
        if case .geminiAI = self { return true }
        return false
    }

    var fallbackReason: String? {
        if case .offlineParser(let reason) = self { return reason }
        return nil
    }
}

struct ScannedDocumentResult: Identifiable {
    let id: UUID
    let scannedAt: Date
    let rawText: String
    let lines: [String]
    let suggestions: [FieldSuggestion]
    var initialDraft: ContactDraft
    var detectedContacts: [DetectedContactCandidate]
    let ignoredNumbers: [IgnoredNumberInfo]
    let extractionEngine: ExtractionEngine
    let documentSummary: String

    init(
        id: UUID = UUID(),
        scannedAt: Date = Date(),
        rawText: String,
        lines: [String],
        suggestions: [FieldSuggestion],
        initialDraft: ContactDraft,
        detectedContacts: [DetectedContactCandidate] = [],
        ignoredNumbers: [IgnoredNumberInfo] = [],
        extractionEngine: ExtractionEngine = .offlineParser(fallbackReason: nil),
        documentSummary: String = ""
    ) {
        self.id = id
        self.scannedAt = scannedAt
        self.rawText = rawText
        self.lines = lines
        self.suggestions = suggestions
        self.initialDraft = initialDraft
        if detectedContacts.isEmpty && initialDraft.hasMinimumSavableData {
            self.detectedContacts = [DetectedContactCandidate(draft: initialDraft)]
        } else {
            self.detectedContacts = detectedContacts
        }
        self.ignoredNumbers = ignoredNumbers
        self.extractionEngine = extractionEngine
        self.documentSummary = documentSummary
    }

    func suggestions(for category: SuggestionCategory) -> [FieldSuggestion] {
        suggestions.filter { $0.category == category }
    }
}

struct ExistingContactMatch: Identifiable, Hashable {
    let id: String
    let partyOrName: String
    let contactName: String
    let phones: [String]
    let emails: [String]
    let address: String
    let matchReason: String
}

struct SavedScanRecord: Identifiable, Codable {
    let id: UUID
    let savedAt: Date
    let partyName: String
    let contactName: String
    let primaryPhone: String
    let primaryEmail: String
    let address: String
    let actionTaken: String

    init(
        id: UUID = UUID(),
        savedAt: Date = Date(),
        partyName: String,
        contactName: String,
        primaryPhone: String,
        primaryEmail: String,
        address: String,
        actionTaken: String
    ) {
        self.id = id
        self.savedAt = savedAt
        self.partyName = partyName
        self.contactName = contactName
        self.primaryPhone = primaryPhone
        self.primaryEmail = primaryEmail
        self.address = address
        self.actionTaken = actionTaken
    }
}
