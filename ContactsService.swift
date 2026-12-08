import Contacts
import Foundation

enum ContactsServiceError: LocalizedError {
    case permissionDenied
    case contactNotFound
    case noSavableFields
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Contacts permission is required to read and save contacts."
        case .contactNotFound:
            return "The selected existing contact could not be found."
        case .noSavableFields:
            return "Add at least a Party Name, Contact Number, or Email Address before saving."
        case .saveFailed(let reason):
            return "Could not save contact: \(reason)"
        }
    }
}

final class ContactsService {
    private let store = CNContactStore()

    private static let readKeys: [CNKeyDescriptor] = [
        CNContactIdentifierKey as CNKeyDescriptor,
        CNContactTypeKey as CNKeyDescriptor,
        CNContactGivenNameKey as CNKeyDescriptor,
        CNContactFamilyNameKey as CNKeyDescriptor,
        CNContactOrganizationNameKey as CNKeyDescriptor,
        CNContactPhoneNumbersKey as CNKeyDescriptor,
        CNContactEmailAddressesKey as CNKeyDescriptor,
        CNContactPostalAddressesKey as CNKeyDescriptor
    ]

    private func hasReadOrWriteAccess() -> Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .authorized { return true }
        if #available(iOS 18.0, *), status.rawValue == 4 { return true }
        return false
    }

    func fetchContacts(matching query: String = "", limit: Int = 200) async throws -> [ExistingContactMatch] {
        guard hasReadOrWriteAccess() else {
            throw ContactsServiceError.permissionDenied
        }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return try await Task.detached(priority: .userInitiated) {
            let request = CNContactFetchRequest(keysToFetch: Self.readKeys)
            request.sortOrder = .givenName

            var results: [ExistingContactMatch] = []
            try self.store.enumerateContacts(with: request) { contact, stop in
                let personName = [contact.givenName, contact.familyName]
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                let party = contact.organizationName
                let phones = contact.phoneNumbers.map { $0.value.stringValue }
                let emails = contact.emailAddresses.map { String($0.value) }
                let address = contact.postalAddresses.first?.value.street ?? ""

                if !trimmedQuery.isEmpty {
                    let haystack = ([party, personName, address] + phones + emails)
                        .joined(separator: " ")
                        .lowercased()
                    let digitQuery = Self.normalizePhoneDigits(trimmedQuery)
                    let digitMatch = !digitQuery.isEmpty && phones.contains {
                        Self.normalizePhoneDigits($0).contains(digitQuery)
                    }
                    if !haystack.contains(trimmedQuery) && !digitMatch {
                        return
                    }
                }

                results.append(
                    ExistingContactMatch(
                        id: contact.identifier,
                        partyOrName: party.isEmpty ? personName : party,
                        contactName: personName,
                        phones: phones,
                        emails: emails,
                        address: address,
                        matchReason: "Saved Contact"
                    )
                )

                if results.count >= limit {
                    stop.pointee = true
                }
            }
            return results
        }.value
    }

    func findMatchingContacts(for draft: ContactDraft) async -> [ExistingContactMatch] {
        guard hasReadOrWriteAccess() else { return [] }

        let targetDigits = Set(
            draft.phones
                .filter(\.isSelected)
                .map { Self.lastTenDigits($0.value) }
                .filter { $0.count >= 7 }
        )
        let targetEmails = Set(
            draft.emails
                .filter(\.isSelected)
                .map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
        let targetParty = draft.partyName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetPerson = draft.contactName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard !targetDigits.isEmpty || !targetEmails.isEmpty || !targetParty.isEmpty || !targetPerson.isEmpty else {
            return []
        }

        return (try? await Task.detached(priority: .userInitiated) {
            let request = CNContactFetchRequest(keysToFetch: Self.readKeys)
            var matches: [ExistingContactMatch] = []

            try self.store.enumerateContacts(with: request) { contact, stop in
                let phones = contact.phoneNumbers.map { $0.value.stringValue }
                let emails = contact.emailAddresses.map { String($0.value) }
                let personName = [contact.givenName, contact.familyName]
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                let address = contact.postalAddresses.first?.value.street ?? ""

                var reasons: [String] = []

                let phoneDigits = Set(phones.map { Self.lastTenDigits($0) }.filter { $0.count >= 7 })
                if !targetDigits.isDisjoint(with: phoneDigits) {
                    reasons.append("Same Number")
                }

                let lowerEmails = Set(emails.map { $0.lowercased() })
                if !targetEmails.isDisjoint(with: lowerEmails) {
                    reasons.append("Same Email")
                }

                if !targetParty.isEmpty && (contact.organizationName.lowercased() == targetParty || personName.lowercased() == targetParty) {
                    reasons.append("Same Party")
                }

                if !targetPerson.isEmpty && personName.lowercased() == targetPerson {
                    reasons.append("Same Name")
                }

                if !reasons.isEmpty {
                    matches.append(
                        ExistingContactMatch(
                            id: contact.identifier,
                            partyOrName: contact.organizationName.isEmpty ? personName : contact.organizationName,
                            contactName: personName,
                            phones: phones,
                            emails: emails,
                            address: address,
                            matchReason: reasons.joined(separator: " • ")
                        )
                    )
                }

                if matches.count >= 5 {
                    stop.pointee = true
                }
            }
            return matches
        }.value) ?? []
    }

    func saveNewContact(draft: ContactDraft) async throws -> String {
        guard hasReadOrWriteAccess() else {
            throw ContactsServiceError.permissionDenied
        }
        guard draft.hasMinimumSavableData else {
            throw ContactsServiceError.noSavableFields
        }

        return try await Task.detached(priority: .userInitiated) {
            let contact = CNMutableContact()
            Self.apply(draft: draft, to: contact, isNewContact: true)

            let saveRequest = CNSaveRequest()
            saveRequest.add(contact, toContainerWithIdentifier: nil)

            do {
                try self.store.execute(saveRequest)
                return contact.identifier
            } catch {
                throw ContactsServiceError.saveFailed(error.localizedDescription)
            }
        }.value
    }

    func updateExistingContact(identifier: String, with draft: ContactDraft) async throws {
        guard hasReadOrWriteAccess() else {
            throw ContactsServiceError.permissionDenied
        }
        guard draft.hasMinimumSavableData else {
            throw ContactsServiceError.noSavableFields
        }

        try await Task.detached(priority: .userInitiated) {
            let predicate = CNContact.predicateForContacts(withIdentifiers: [identifier])
            let existing = try self.store.unifiedContacts(matching: predicate, keysToFetch: Self.readKeys)
            guard let mutable = existing.first?.mutableCopy() as? CNMutableContact else {
                throw ContactsServiceError.contactNotFound
            }

            Self.apply(draft: draft, to: mutable, isNewContact: false)

            let saveRequest = CNSaveRequest()
            saveRequest.update(mutable)

            do {
                try self.store.execute(saveRequest)
            } catch {
                throw ContactsServiceError.saveFailed(error.localizedDescription)
            }
        }.value
    }

    private static func apply(draft: ContactDraft, to contact: CNMutableContact, isNewContact: Bool) {
        let party = draft.partyName.trimmingCharacters(in: .whitespacesAndNewlines)
        let person = draft.contactName.trimmingCharacters(in: .whitespacesAndNewlines)

        if !party.isEmpty && (isNewContact || contact.organizationName.isEmpty) {
            contact.organizationName = party
        }

        if !person.isEmpty {
            let parts = person.split(separator: " ").map(String.init)
            if isNewContact || contact.givenName.isEmpty {
                contact.givenName = parts.first ?? person
                if parts.count > 1 && (isNewContact || contact.familyName.isEmpty) {
                    contact.familyName = parts.dropFirst().joined(separator: " ")
                }
            }
        } else if isNewContact && !party.isEmpty {
            // Save as an organization contact so Party Name appears as the primary display name in iPhone Contacts.
            contact.contactType = .organization
            contact.organizationName = party
        }

        // Merge contact numbers without duplicating existing digits
        var existingDigits = Set(contact.phoneNumbers.map { lastTenDigits($0.value.stringValue) })
        var updatedPhones = contact.phoneNumbers
        for entry in draft.phones where entry.isSelected {
            let value = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            let digits = lastTenDigits(value)
            if !digits.isEmpty && existingDigits.contains(digits) { continue }
            if !digits.isEmpty { existingDigits.insert(digits) }
            let label = mapPhoneLabel(entry.label)
            updatedPhones.append(CNLabeledValue(label: label, value: CNPhoneNumber(stringValue: value)))
        }
        contact.phoneNumbers = updatedPhones

        // Merge email addresses without duplicates
        var existingEmails = Set(contact.emailAddresses.map { String($0.value).lowercased() })
        var updatedEmails = contact.emailAddresses
        for entry in draft.emails where entry.isSelected {
            let value = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            let lower = value.lowercased()
            if existingEmails.contains(lower) { continue }
            existingEmails.insert(lower)
            updatedEmails.append(CNLabeledValue(label: CNLabelWork, value: value as NSString))
        }
        contact.emailAddresses = updatedEmails

        // Address
        let addr = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !addr.isEmpty && (isNewContact || contact.postalAddresses.isEmpty) {
            let postal = CNMutablePostalAddress()
            postal.street = addr
            contact.postalAddresses.append(CNLabeledValue(label: CNLabelWork, value: postal))
        }
    }

    private static func mapPhoneLabel(_ label: String) -> String {
        switch label.lowercased() {
        case "mobile": return CNLabelPhoneNumberMobile
        case "whatsapp": return "WhatsApp"
        case "work", "office": return CNLabelWork
        case "home": return CNLabelHome
        case "main": return CNLabelPhoneNumberMain
        case "other": return CNLabelOther
        default: return CNLabelPhoneNumberMobile
        }
    }

    static func normalizePhoneDigits(_ raw: String) -> String {
        raw.filter(\.isNumber)
    }

    static func lastTenDigits(_ raw: String) -> String {
        let digits = normalizePhoneDigits(raw)
        if digits.count > 10 {
            return String(digits.suffix(10))
        }
        return digits
    }
}
