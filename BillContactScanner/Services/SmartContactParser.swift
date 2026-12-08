import CoreGraphics
import Foundation
import NaturalLanguage

final class SmartContactParser {
    private static let partySuffixKeywords: [String] = [
        "pvt ltd", "pvt. ltd", "private limited", "ltd", "llp", "inc", "corp",
        "enterprises", "enterprise", "industries", "traders", "trading", "textiles",
        "textile", "fabrics", "mills", "mill", "sarees", "synthetics", "silk",
        "cotton", "handloom", "garments", "apparel", "impex", "exports", "imports",
        "associates", "agency", "agencies", "brothers", "bros", "sons", "co.", "& co",
        "mart", "emporium", "store", "stores", "solutions", "services", "logistics",
        "hardware", "pharma", "jewellers", "builders", "motors", "studio", "group",
        "technologies", "tech", "systems", "consultants", "clinic", "hospital"
    ]

    private static let partyLabels: [String] = [
        "party name", "party", "firm name", "firm", "company name", "company",
        "bill to", "billed to", "buyer", "customer name", "customer", "sold to",
        "consignee", "client", "supplier", "vendor", "account", "a/c", "from", "to"
    ]

    private static let contactLabels: [String] = [
        "contact person", "contact name", "contact", "kind attn", "attn",
        "prop.", "prop", "proprietor", "manager", "name", "mr.", "mrs.", "ms.", "shri", "smt"
    ]

    private static let businessCardRoleKeywords: [String] = [
        "director", "managing director", "md", "ceo", "founder", "co-founder",
        "proprietor", "partner", "owner", "manager", "general manager", "sales",
        "marketing", "executive", "consultant", "engineer", "architect", "advocate",
        "chartered accountant", "doctor", "dr.", "head", "president", "vp", "officer"
    ]

    private static let addressLabels: [String] = [
        "address", "addr", "add", "office", "shop", "godown", "works", "location", "branch"
    ]

    private static let noiseLineKeywords: [String] = [
        "tax invoice", "invoice", "cash memo", "bill no", "invoice no", "challan",
        "date", "gstin", "pan no", "state code", "hsn", "sac", "qty", "rate",
        "amount", "total", "grand total", "subtotal", "cgst", "sgst", "igst",
        "terms & conditions", "subject to", "thank you", "e. & o.e", "original",
        "duplicate", "bank details", "ifsc", "account no"
    ]

    func parse(lines: [String]) -> ScannedDocumentResult {
        let recognized = lines.map { RecognizedTextLine(text: $0, boundingBox: .zero) }
        return parse(recognizedLines: recognized)
    }

    func parse(recognizedLines: [RecognizedTextLine]) -> ScannedDocumentResult {
        let expanded = recognizedLines.flatMap { item -> [RecognizedTextLine] in
            splitMultiFieldLine(item.text).compactMap { segment in
                let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : RecognizedTextLine(text: trimmed, boundingBox: item.boundingBox)
            }
        }

        let plainLines = expanded.map(\.text)
        let maxHeight = expanded.map(\.boundingBox.height).max() ?? 0

        var suggestions: [FieldSuggestion] = []
        suggestions.append(contentsOf: extractPhones(from: plainLines))
        suggestions.append(contentsOf: extractEmails(from: plainLines))
        suggestions.append(contentsOf: extractLabeledFields(from: plainLines))
        suggestions.append(contentsOf: extractProminentAndBusinessCardEntities(from: expanded, maxHeight: maxHeight))
        suggestions.append(contentsOf: extractNLPNamesAndParties(from: plainLines))
        suggestions.append(contentsOf: extractAddressCandidates(from: plainLines))

        let deduped = deduplicate(suggestions)
            .sorted { lhs, rhs in
                if lhs.confidence != rhs.confidence {
                    return lhs.confidence > rhs.confidence
                }
                return lhs.value.count < rhs.value.count
            }

        let draft = buildInitialDraft(from: deduped)
        return ScannedDocumentResult(
            rawText: recognizedLines.map(\.text).joined(separator: "\n"),
            lines: recognizedLines.map(\.text),
            suggestions: deduped,
            initialDraft: draft
        )
    }

    // MARK: - Split Combined Lines

    private func splitMultiFieldLine(_ line: String) -> [String] {
        if line.contains("|") {
            return line.components(separatedBy: "|")
        }
        if line.contains("•") {
            return line.components(separatedBy: "•")
        }
        return [line]
    }

    // MARK: - Contact Number Detection & Label Inference

    private func extractPhones(from lines: [String]) -> [FieldSuggestion] {
        var found: [FieldSuggestion] = []
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
        let pattern = #"(?:\+?\d{1,3}[\s\-\.]?)?(?:\(?\d{2,5}\)?[\s\-\.]?)?\d{3,5}[\s\-\.]?\d{4,6}"#
        let regex = try? NSRegularExpression(pattern: pattern)

        for line in lines {
            let lower = line.lowercased()
            let hasPhoneHint = lower.contains("ph") || lower.contains("mob") || lower.contains("tel")
                || lower.contains("cell") || lower.contains("whatsapp") || lower.contains("call")
                || lower.contains("contact") || lower.contains("+91")
                || lower.hasPrefix("m:") || lower.hasPrefix("o:") || lower.hasPrefix("t:")
            let isLikelyNonPhoneLine = !hasPhoneHint && (
                lower.contains("gstin") || lower.contains("pan") || lower.contains("ifsc")
                    || lower.contains("a/c") || lower.contains("account no") || lower.contains("invoice no")
                    || lower.contains("bill no") || lower.contains("challan")
            )
            if isLikelyNonPhoneLine { continue }

            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)

            if let matches = detector?.matches(in: line, options: [], range: fullRange) {
                for match in matches {
                    if let raw = match.phoneNumber, let cleaned = normalizePhoneCandidate(raw) {
                        let conf = hasPhoneHint ? 0.98 : 0.90
                        found.append(FieldSuggestion(category: .phone, value: cleaned, confidence: conf, sourceLine: line))
                    }
                }
            }

            if let matches = regex?.matches(in: line, options: [], range: fullRange) {
                for match in matches {
                    let raw = nsLine.substring(with: match.range)
                    if let cleaned = normalizePhoneCandidate(raw) {
                        let conf = hasPhoneHint ? 0.95 : 0.82
                        found.append(FieldSuggestion(category: .phone, value: cleaned, confidence: conf, sourceLine: line))
                    }
                }
            }
        }
        return found
    }

    private func inferPhoneLabel(from sourceLine: String, index: Int) -> String {
        let lower = sourceLine.lowercased()
        if lower.contains("whatsapp") || lower.contains("w/a") { return "WhatsApp" }
        if lower.contains("office") || lower.contains("off") || lower.contains("tel") || lower.contains("desk") || lower.hasPrefix("o:") {
            return "Office"
        }
        if lower.contains("work") { return "Work" }
        if lower.contains("home") || lower.contains("res") { return "Home" }
        if lower.contains("main") { return "Main" }
        return index == 0 ? "Mobile" : "Work"
    }

    private func normalizePhoneCandidate(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isNumber)
        guard digits.count >= 10 && digits.count <= 13 else { return nil }
        if digits.count == 8 { return nil }
        if digits.count == 10 {
            return digits
        }
        if trimmed.hasPrefix("+") {
            return "+\(digits)"
        }
        return digits
    }

    // MARK: - Email Address Detection

    private func extractEmails(from lines: [String]) -> [FieldSuggestion] {
        var found: [FieldSuggestion] = []
        let emailPattern = #"[A-Z0-9a-z._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
        let regex = try? NSRegularExpression(pattern: emailPattern)

        for line in lines {
            let sanitized = line
                .replacingOccurrences(of: " @ ", with: "@")
                .replacingOccurrences(of: "@ ", with: "@")
                .replacingOccurrences(of: " @", with: "@")
                .replacingOccurrences(of: ",com", with: ".com")
                .replacingOccurrences(of: ",in", with: ".in")

            let nsLine = sanitized as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            if let matches = regex?.matches(in: sanitized, options: [], range: range) {
                for match in matches {
                    let email = nsLine.substring(with: match.range).lowercased()
                    found.append(FieldSuggestion(category: .email, value: email, confidence: 0.97, sourceLine: line))
                }
            }
        }
        return found
    }

    // MARK: - Labeled Field Extraction

    private func extractLabeledFields(from lines: [String]) -> [FieldSuggestion] {
        var found: [FieldSuggestion] = []

        for (index, line) in lines.enumerated() {
            let nextLine = index + 1 < lines.count ? lines[index + 1] : nil

            if let value = extractValue(in: line, nextLine: nextLine, matchingLabels: Self.partyLabels) {
                found.append(FieldSuggestion(category: .partyName, value: value, confidence: 0.94, sourceLine: line))
            }
            if let value = extractValue(in: line, nextLine: nextLine, matchingLabels: Self.contactLabels) {
                found.append(FieldSuggestion(category: .contactName, value: value, confidence: 0.90, sourceLine: line))
            }
            if let value = extractValue(in: line, nextLine: nextLine, matchingLabels: Self.addressLabels, stripTrailingContactTokens: false) {
                let mergedAddress = mergeAddressContinuation(initial: value, lines: lines, startingAfter: index)
                found.append(FieldSuggestion(category: .address, value: mergedAddress, confidence: 0.91, sourceLine: line))
            }

            if let msValue = extractMessersValue(from: line) {
                found.append(FieldSuggestion(category: .partyName, value: msValue, confidence: 0.93, sourceLine: line))
            }
        }

        return found
    }

    private func extractValue(
        in line: String,
        nextLine: String?,
        matchingLabels labels: [String],
        stripTrailingContactTokens: Bool = true
    ) -> String? {
        let lower = line.lowercased()
        for label in labels {
            let escaped = NSRegularExpression.escapedPattern(for: label)
            let pattern = #"(?i)\b"# + escaped + #"\s*[:\-\.]?\s*(.+)$"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
               match.numberOfRanges > 1 {
                let captured = (line as NSString).substring(with: match.range(at: 1))
                let cleaned = stripTrailingContactTokens ? cleanCapturedEntity(captured) : captured.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-.|"))
                if !cleaned.isEmpty && !isNoiseLine(cleaned) {
                    return cleaned
                }
            }

            let trimmedLower = lower.trimmingCharacters(in: CharacterSet(charactersIn: " :.-"))
            if trimmedLower == label, let next = nextLine {
                let cleaned = stripTrailingContactTokens ? cleanCapturedEntity(next) : next.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-.|"))
                if !cleaned.isEmpty && !isNoiseLine(cleaned) {
                    return cleaned
                }
            }
        }
        return nil
    }

    private func extractMessersValue(from line: String) -> String? {
        let pattern = #"(?i)\bM\s*/\s*S\.?\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        let raw = (line as NSString).substring(with: match.range(at: 1))
        let cleaned = cleanCapturedEntity(raw)
        return cleaned.isEmpty ? nil : cleaned
    }

    // MARK: - Business Card & Prominent Header Heuristics

    private func extractProminentAndBusinessCardEntities(
        from lines: [RecognizedTextLine],
        maxHeight: CGFloat
    ) -> [FieldSuggestion] {
        var found: [FieldSuggestion] = []

        for (index, item) in lines.enumerated() {
            let line = item.text
            let cleaned = cleanCapturedEntity(line)
            guard cleaned.count >= 3, cleaned.count <= 65 else { continue }
            guard !isNoiseLine(cleaned) else { continue }
            guard !looksLikeContactOrNumericOnly(cleaned) else { continue }
            guard !looksLikeURL(cleaned) else { continue }

            let lower = cleaned.lowercased()
            let hasBusinessWord = Self.partySuffixKeywords.contains { lower.contains($0) }
            let isRoleLine = Self.businessCardRoleKeywords.contains { lower == $0 || lower.contains($0) }

            // On business cards, the line right above a role/designation (e.g., "Director", "Proprietor") is usually the Contact Name.
            if isRoleLine && index > 0 {
                let prevCleaned = cleanCapturedEntity(lines[index - 1].text)
                let prevLower = prevCleaned.lowercased()
                let prevIsCompany = Self.partySuffixKeywords.contains { prevLower.contains($0) }
                if prevCleaned.count >= 3 && !prevIsCompany && !looksLikeContactOrNumericOnly(prevCleaned) && !isNoiseLine(prevCleaned) {
                    found.append(FieldSuggestion(category: .contactName, value: prevCleaned, confidence: 0.92, sourceLine: lines[index - 1].text))
                }
                continue
            }

            // Font size boost from Vision boundingBox height (key signal on business cards and letterheads)
            let relativeHeight = maxHeight > 0 ? item.boundingBox.height / maxHeight : 0
            let heightBonus: Double = relativeHeight >= 0.72 ? 0.12 : (relativeHeight >= 0.50 ? 0.06 : 0.0)

            if hasBusinessWord {
                let base = index < 6 ? 0.88 : 0.80
                found.append(FieldSuggestion(category: .partyName, value: cleaned, confidence: min(0.97, base + heightBonus), sourceLine: line))
            } else if index < 5 || relativeHeight >= 0.72 {
                let letterCount = cleaned.filter(\.isLetter).count
                let upperCount = cleaned.filter(\.isUppercase).count
                let isProminentTitle = letterCount >= 4 && (Double(upperCount) / Double(max(letterCount, 1)) > 0.6)
                let base = isProminentTitle ? 0.82 : 0.72
                found.append(FieldSuggestion(category: .partyName, value: cleaned, confidence: min(0.95, base + heightBonus), sourceLine: line))
            }
        }

        return found
    }

    // MARK: - Apple NaturalLanguage Name & Party Tagging

    private func extractNLPNamesAndParties(from lines: [String]) -> [FieldSuggestion] {
        var found: [FieldSuggestion] = []
        let tagger = NLTagger(tagSchemes: [.nameType])

        for (index, line) in lines.prefix(35).enumerated() {
            guard !isNoiseLine(line) && !looksLikeURL(line) else { continue }
            tagger.string = line
            let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
            tagger.enumerateTags(in: line.startIndex..<line.endIndex, unit: .word, scheme: .nameType, options: options) { tag, tokenRange in
                guard let tag else { return true }
                let token = String(line[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard token.count >= 3, token.count <= 50 else { return true }

                switch tag {
                case .personalName:
                    let conf = index < 12 ? 0.84 : 0.74
                    found.append(FieldSuggestion(category: .contactName, value: token, confidence: conf, sourceLine: line))
                case .organizationName:
                    found.append(FieldSuggestion(category: .partyName, value: token, confidence: 0.80, sourceLine: line))
                default:
                    break
                }
                return true
            }
        }
        return found
    }

    // MARK: - Address Heuristic

    private func extractAddressCandidates(from lines: [String]) -> [FieldSuggestion] {
        var found: [FieldSuggestion] = []
        let pinRegex = try? NSRegularExpression(pattern: #"\b\d{5,6}\b"#)
        let addressWords = [
            "road", "rd", "street", "st", "avenue", "ave", "suite", "ste",
            "market", "mkt", "nagar", "marg", "floor", "flr", "shop", "plot",
            "ring road", "industrial", "estate", "phase", "sector", "opp", "near",
            "complex", "bazar", "bazaar", "lane", "chowk", "colony", "society",
            "park", "tower", "building", "plaza", "heights", "chamber", "chambers"
        ]

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            if lower.contains("@") || looksLikeURL(line) || isNoiseLine(line) { continue }
            let range = NSRange(location: 0, length: (line as NSString).length)
            let hasPin = pinRegex?.firstMatch(in: line, range: range) != nil
            let hasAddrWord = addressWords.contains { lower.contains($0) }
            if (hasPin || hasAddrWord) && line.count >= 8 {
                let merged = mergeAddressContinuation(initial: line, lines: lines, startingAfter: index)
                found.append(FieldSuggestion(category: .address, value: merged, confidence: hasPin ? 0.89 : 0.75, sourceLine: line))
            }
        }
        return found
    }

    private func mergeAddressContinuation(initial: String, lines: [String], startingAfter index: Int) -> String {
        var parts = [initial.trimmingCharacters(in: .whitespacesAndNewlines)]
        let pinRegex = try? NSRegularExpression(pattern: #"\b\d{5,6}\b"#)

        if index + 1 < lines.count {
            let next = lines[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            let nextLower = next.lowercased()
            let looksLikeContactField = nextLower.contains("@")
                || looksLikeURL(next)
                || nextLower.contains("mob")
                || nextLower.contains("ph:")
                || nextLower.contains("tel")
                || nextLower.contains("gstin")
                || isNoiseLine(next)
            let nextRange = NSRange(location: 0, length: (next as NSString).length)
            let nextHasPin = pinRegex?.firstMatch(in: next, range: nextRange) != nil
            if !looksLikeContactField && !next.isEmpty && (nextHasPin || next.contains(",") || next.count <= 45) {
                parts.append(next)
            }
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Auto-Selection Draft Builder & Cleanup

    private func buildInitialDraft(from suggestions: [FieldSuggestion]) -> ContactDraft {
        var draft = ContactDraft()

        // Auto-select all distinct detected numbers (up to 4) with inferred labels (Mobile, WhatsApp, Office, Work)
        let phones = suggestions.filter { $0.category == .phone }
        draft.phones = phones.prefix(4).enumerated().map { idx, item in
            let label = inferPhoneLabel(from: item.sourceLine, index: idx)
            return LabeledEntry(label: label, value: item.value, isSelected: true)
        }

        // Auto-select detected email addresses
        let emails = suggestions.filter { $0.category == .email }
        draft.emails = emails.prefix(3).enumerated().map { _, item in
            LabeledEntry(label: "Work", value: item.value, isSelected: true)
        }

        // Auto-select top Party Name & Contact Name (avoid duplicating the exact same string in both)
        let bestParty = suggestions.first(where: { $0.category == .partyName })?.value ?? ""
        let bestPerson = suggestions.first(where: {
            $0.category == .contactName && $0.value.lowercased() != bestParty.lowercased()
        })?.value ?? ""

        draft.partyName = bestParty
        draft.contactName = bestPerson
        draft.address = suggestions.first(where: { $0.category == .address })?.value ?? ""

        return draft
    }

    private func cleanCapturedEntity(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-.|"))
        if let range = text.range(of: #"(?i)\b(ph|mob|tel|email|e-mail|gstin|www\.|http)\b.*$"#, options: .regularExpression) {
            text = String(text[..<range.lowerBound])
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-.|"))
    }

    private func isNoiseLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return Self.noiseLineKeywords.contains { lower == $0 || lower.hasPrefix($0 + ":") || lower.hasPrefix($0 + " ") }
    }

    private func looksLikeURL(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("www.") || lower.contains("http://") || lower.contains("https://")
    }

    private func looksLikeContactOrNumericOnly(_ line: String) -> Bool {
        if line.contains("@") { return true }
        let letters = line.filter(\.isLetter).count
        let digits = line.filter(\.isNumber).count
        return letters < 3 || digits > letters
    }

    private func deduplicate(_ items: [FieldSuggestion]) -> [FieldSuggestion] {
        var bestByKey: [String: FieldSuggestion] = [:]
        for item in items {
            let normalizedVal: String
            if item.category == .phone {
                normalizedVal = ContactsService.lastTenDigits(item.value)
            } else {
                normalizedVal = item.value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !normalizedVal.isEmpty else { continue }
            let key = "\(item.category.rawValue)|\(normalizedVal)"
            if let existing = bestByKey[key] {
                if item.confidence > existing.confidence {
                    bestByKey[key] = item
                }
            } else {
                bestByKey[key] = item
            }
        }
        return Array(bestByKey.values)
    }
}
