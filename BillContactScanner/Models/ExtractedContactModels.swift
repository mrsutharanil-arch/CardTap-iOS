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

struct ContactDraft: Codable, Equatable {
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

struct ScannedDocumentResult: Identifiable {
    let id: UUID
    let scannedAt: Date
    let rawText: String
    let lines: [String]
    let suggestions: [FieldSuggestion]
    var initialDraft: ContactDraft

    init(
        id: UUID = UUID(),
        scannedAt: Date = Date(),
        rawText: String,
        lines: [String],
        suggestions: [FieldSuggestion],
        initialDraft: ContactDraft
    ) {
        self.id = id
        self.scannedAt = scannedAt
        self.rawText = rawText
        self.lines = lines
        self.suggestions = suggestions
        self.initialDraft = initialDraft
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
