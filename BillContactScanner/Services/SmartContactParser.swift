import CoreGraphics
import Foundation
import NaturalLanguage

final class SmartContactParser {
    private static let partySuffixKeywords: [String] = [
        "pvt ltd", "pvt. ltd", "private limited", "ltd", "llp", "inc", "corp",
        "corporation", "enterprises", "enterprise", "industries", "industry",
        "traders", "trading", "textiles", "textile", "fabrics", "fabric",
        "mills", "mill", "sarees", "synthetics", "silk", "cotton", "handloom",
        "garments", "apparel", "fashion", "creation", "creations", "collection",
        "impex", "exports", "imports", "associates", "agency", "agencies",
        "brothers", "bros", "sons", "co.", "& co", "mart", "emporium", "store",
        "stores", "solutions", "services", "logistics", "hardware", "pharma",
        "pharmacy", "jewellers", "jewels", "builders", "infra", "constructions",
        "motors", "studio", "group", "technologies", "tech", "systems",
        "consultants", "clinic", "hospital", "chemicals", "engineering",
        "electronics", "print", "packaging", "foods", "furniture", "optical"
    ]

    private static let explicitPartyLabels: [String] = [
        "party name", "party", "firm name", "firm", "company name", "company",
        "bill to", "billed to", "ship to", "buyer", "customer name", "customer",
        "sold to", "consignee", "supplier", "vendor", "seller", "billed by"
    ]

    /// Short/ambiguous party labels that require a colon, dash, or standalone header line.
    private static let strictSeparatorPartyLabels: [String] = [
        "to", "from", "client", "account", "a/c"
    ]

    private static let contactLabels: [String] = [
        "contact person", "contact name", "kind attn", "attn",
        "proprietor", "prop.", "prop", "director", "partner", "owner", "manager"
    ]

    private static let strictSeparatorContactLabels: [String] = [
        "contact", "name", "person"
    ]

    private static let honorificPrefixes: [String] = [
        "mr.", "mr", "mrs.", "mrs", "ms.", "ms", "miss", "dr.", "dr",
        "shri", "smt.", "smt", "er.", "ca", "adv.", "prof."
    ]

    private static let businessCardRoleKeywords: [String] = [
        "managing director", "director", "md", "ceo", "cfo", "cto",
        "co-founder", "founder", "proprietor", "partner", "owner",
        "general manager", "manager", "sales manager", "marketing",
        "executive", "consultant", "engineer", "architect", "advocate",
        "chartered accountant", "doctor", "president", "vice president", "vp", "head"
    ]

    private static let addressLabels: [String] = [
        "address", "addr", "office address", "registered office", "work address",
        "billing address", "shipping address", "location", "branch"
    ]

    private static let strictSeparatorAddressLabels: [String] = [
        "add", "office", "shop", "godown", "works"
    ]

    private static let addressWords: [String] = [
        "road", "rd", "street", "st", "avenue", "ave", "suite", "ste",
        "market", "mkt", "nagar", "marg", "floor", "flr", "shop", "plot",
        "ring road", "industrial", "estate", "phase", "sector", "opp", "near",
        "complex", "bazar", "bazaar", "lane", "chowk", "colony", "society",
        "park", "tower", "building", "plaza", "heights", "chamber", "chambers",
        "block", "ward", "dist", "district", "taluka", "state", "india",
        "gujarat", "maharashtra", "delhi", "karnataka", "rajasthan", "tamil nadu",
        "surat", "ahmedabad", "mumbai", "pune", "bengaluru", "bangalore", "jaipur"
    ]

    private static let noiseLineKeywords: [String] = [
        "tax invoice", "retail invoice", "proforma invoice", "invoice",
        "bill of supply", "cash memo", "credit note", "debit note",
        "delivery challan", "challan", "quotation", "estimate", "purchase order",
        "bill no", "invoice no", "inv no", "order no", "ref no", "sr no",
        "original for recipient", "duplicate for transporter", "triplicate",
        "authorized signatory", "authorised signatory", "customer signature",
        "subject to", "terms & conditions", "terms and conditions",
        "goods once sold", "thank you", "visit again", "e. & o.e",
        "gstin", "gst no", "uin", "pan no", "pan:", "cin:", "fssai",
        "state code", "hsn", "sac", "irn", "ack no", "e-way bill", "eway bill",
        "qty", "rate", "amount", "total", "grand total", "subtotal", "taxable",
        "cgst", "sgst", "igst", "round off", "discount", "net payable",
        "bank details", "bank name", "ifsc", "swift", "rtgs", "neft", "upi",
        "account no", "a/c no", "date", "dated", "page "
    ]

    private static let boundarySectionHeaders: [String] = [
        "bill to", "billed to", "ship to", "shipped to", "buyer",
        "consignee", "sold to", "customer details", "party details",
        "supplier", "seller", "billed by", "from"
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

        let (phoneSuggestions, ignoredNumbers) = extractPhonesAndIgnored(from: plainLines)

        var suggestions: [FieldSuggestion] = []
        suggestions.append(contentsOf: phoneSuggestions)
        suggestions.append(contentsOf: extractEmails(from: plainLines))
        suggestions.append(contentsOf: extractLabeledFields(from: plainLines))
        suggestions.append(contentsOf: extractProminentAndBusinessCardEntities(from: expanded, maxHeight: maxHeight))
        suggestions.append(contentsOf: extractNLPAndHumanNames(from: plainLines))
        suggestions.append(contentsOf: extractAddressCandidates(from: plainLines))

        let deduped = deduplicate(suggestions)
            .sorted { lhs, rhs in
                if lhs.confidence != rhs.confidence {
                    return lhs.confidence > rhs.confidence
                }
                return lhs.value.count < rhs.value.count
            }

        let contacts = buildDetectedContacts(from: expanded, maxHeight: maxHeight, globalSuggestions: deduped)
        let primaryDraft = contacts.first?.draft ?? buildInitialDraft(from: deduped)

        let summary: String
        if contacts.isEmpty {
            summary = "No complete contact found offline. Review scanned lines below."
        } else if contacts.count == 1 {
            summary = "Found 1 contact using on-device parser."
        } else {
            summary = "Found \(contacts.count) contacts with relative details."
        }

        return ScannedDocumentResult(
            rawText: recognizedLines.map(\.text).joined(separator: "\n"),
            lines: recognizedLines.map(\.text),
            suggestions: deduped,
            initialDraft: primaryDraft,
            detectedContacts: contacts,
            ignoredNumbers: ignoredNumbers,
            extractionEngine: .offlineParser(fallbackReason: nil),
            documentSummary: summary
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

    // MARK: - Multi-Contact Block Builder

    private func buildDetectedContacts(
        from expanded: [RecognizedTextLine],
        maxHeight: CGFloat,
        globalSuggestions: [FieldSuggestion]
    ) -> [DetectedContactCandidate] {
        let blocks = splitIntoContactBlocks(expanded)
        guard blocks.count > 1 else {
            let single = buildInitialDraft(from: globalSuggestions)
            if single.hasMinimumSavableData {
                return [
                    DetectedContactCandidate(
                        draft: single,
                        role: "Primary Contact",
                        summary: "Extracted from document",
                        confidence: 0.82
                    )
                ]
            }
            return []
        }

        var candidates: [DetectedContactCandidate] = []
        for block in blocks {
            let lines = block.lines.map(\.text)
            let (phones, _) = extractPhonesAndIgnored(from: lines)
            var blockSuggestions: [FieldSuggestion] = []
            blockSuggestions.append(contentsOf: phones)
            blockSuggestions.append(contentsOf: extractEmails(from: lines))
            blockSuggestions.append(contentsOf: extractLabeledFields(from: lines))
            blockSuggestions.append(contentsOf: extractProminentAndBusinessCardEntities(from: block.lines, maxHeight: maxHeight))
            blockSuggestions.append(contentsOf: extractNLPAndHumanNames(from: lines))
            blockSuggestions.append(contentsOf: extractAddressCandidates(from: lines))

            let dedupedBlock = deduplicate(blockSuggestions).sorted { $0.confidence > $1.confidence }
            let draft = buildInitialDraft(from: dedupedBlock)
            if draft.hasMinimumSavableData {
                candidates.append(
                    DetectedContactCandidate(
                        draft: draft,
                        role: block.label,
                        summary: "\(block.label) section",
                        confidence: 0.82
                    )
                )
            }
        }

        // Deduplicate nearly identical contacts across blocks
        var unique: [DetectedContactCandidate] = []
        for candidate in candidates {
            let isDup = unique.contains { existing in
                let sameParty = !candidate.draft.partyName.isEmpty
                    && existing.draft.partyName.caseInsensitiveCompare(candidate.draft.partyName) == .orderedSame
                let samePerson = !candidate.draft.contactName.isEmpty
                    && existing.draft.contactName.caseInsensitiveCompare(candidate.draft.contactName) == .orderedSame
                let existingDigits = Set(existing.draft.phones.map { ContactsService.lastTenDigits($0.value) }.filter { !$0.isEmpty })
                let candDigits = Set(candidate.draft.phones.map { ContactsService.lastTenDigits($0.value) }.filter { !$0.isEmpty })
                let samePhone = !existingDigits.isEmpty && !existingDigits.isDisjoint(with: candDigits)
                return (sameParty && (samePerson || samePhone)) || (samePerson && samePhone)
            }
            if !isDup {
                unique.append(candidate)
            }
        }

        if unique.isEmpty {
            let fallback = buildInitialDraft(from: globalSuggestions)
            if fallback.hasMinimumSavableData {
                return [DetectedContactCandidate(draft: fallback, role: "Primary Contact", confidence: 0.78)]
            }
        }
        return unique
    }

    private struct ContactBlock {
        let label: String
        var lines: [RecognizedTextLine]
    }

    private func splitIntoContactBlocks(_ lines: [RecognizedTextLine]) -> [ContactBlock] {
        var blocks: [ContactBlock] = []
        var currentLabel = "Seller / Primary"
        var currentLines: [RecognizedTextLine] = []

        for line in lines {
            if let headerLabel = matchingBoundaryHeader(line.text), !currentLines.isEmpty {
                blocks.append(ContactBlock(label: currentLabel, lines: currentLines))
                currentLabel = headerLabel
                currentLines = [line]
            } else {
                currentLines.append(line)
            }
        }

        if !currentLines.isEmpty {
            blocks.append(ContactBlock(label: currentLabel, lines: currentLines))
        }

        return blocks
    }

    private func matchingBoundaryHeader(_ line: String) -> String? {
        let lower = line.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for header in Self.boundarySectionHeaders {
            if lower == header || lower.hasPrefix(header + ":") || lower.hasPrefix(header + " -") || lower.hasPrefix(header + " ") {
                if header.contains("bill") || header.contains("buyer") || header.contains("customer") || header.contains("consignee") || header.contains("sold") || header.contains("party") {
                    return "Buyer / Party"
                }
                if header.contains("ship") {
                    return "Shipping Contact"
                }
                return "Supplier / From"
            }
        }
        return nil
    }

    // MARK: - Contact Number Detection & Non-Contact Number Filtering

    private func extractPhonesAndIgnored(from lines: [String]) -> ([FieldSuggestion], [IgnoredNumberInfo]) {
        var found: [FieldSuggestion] = []
        var ignored: [IgnoredNumberInfo] = []
        var seenIgnored = Set<String>()

        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
        let phonePattern = #"(?:\+?\d{1,3}[\s\-\.]?)?(?:\(?\d{2,5}\)?[\s\-\.]?)?\d{3,5}[\s\-\.]?\d{4,6}"#
        let phoneRegex = try? NSRegularExpression(pattern: phonePattern)
        let longNumberRegex = try? NSRegularExpression(pattern: #"[A-Z0-9]*\d{6,}[A-Z0-9\-/]*"#)

        func recordIgnored(_ value: String, reason: String, sourceLine: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 5 else { return }
            let key = "\(trimmed.lowercased())|\(reason)"
            if !seenIgnored.contains(key) {
                seenIgnored.insert(key)
                ignored.append(IgnoredNumberInfo(value: trimmed, reason: reason, sourceLine: sourceLine))
            }
        }

        for line in lines {
            let lower = line.lowercased()
            let hasPhoneHint = hasExplicitPhoneHint(lower)
            let nonPhoneReason = nonContactNumberReason(forLowerLine: lower)

            if let reason = nonPhoneReason, !hasPhoneHint {
                let nsLine = line as NSString
                let range = NSRange(location: 0, length: nsLine.length)
                if let matches = longNumberRegex?.matches(in: line, range: range) {
                    for match in matches {
                        let token = nsLine.substring(with: match.range)
                        if token.filter(\.isNumber).count >= 6 {
                            recordIgnored(token, reason: reason, sourceLine: line)
                        }
                    }
                }
                continue
            }

            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            let isAddressContext = !hasPhoneHint && (Self.addressWords.contains { lower.contains($0) } || lower.contains("pin"))

            var candidatesFromLine: [(raw: String, conf: Double)] = []
            if let matches = detector?.matches(in: line, options: [], range: fullRange) {
                for match in matches {
                    if let raw = match.phoneNumber {
                        candidatesFromLine.append((raw, hasPhoneHint ? 0.98 : 0.88))
                    }
                }
            }
            if let matches = phoneRegex?.matches(in: line, options: [], range: fullRange) {
                for match in matches {
                    let raw = nsLine.substring(with: match.range)
                    candidatesFromLine.append((raw, hasPhoneHint ? 0.95 : 0.80))
                }
            }

            for item in candidatesFromLine {
                if isAddressContext && !hasExplicitPlusOrPhoneSeparator(item.raw) {
                    recordIgnored(item.raw, reason: "Address / Pin Code", sourceLine: line)
                    continue
                }

                switch validatePhoneCandidate(item.raw, hasPhoneHint: hasPhoneHint) {
                case .valid(let cleaned):
                    found.append(FieldSuggestion(category: .phone, value: cleaned, confidence: item.conf, sourceLine: line))
                case .rejected(let reason):
                    if item.raw.filter(\.isNumber).count >= 6 {
                        recordIgnored(item.raw, reason: reason, sourceLine: line)
                    }
                }
            }
        }

        return (found, ignored)
    }

    private enum PhoneValidationResult {
        case valid(String)
        case rejected(String)
    }

    private func hasExplicitPhoneHint(_ lower: String) -> Bool {
        lower.contains("ph") || lower.contains("mob") || lower.contains("tel")
            || lower.contains("cell") || lower.contains("whatsapp") || lower.contains("w/a")
            || lower.contains("call") || lower.contains("contact") || lower.contains("+91")
            || lower.contains("helpline") || lower.contains("toll free")
            || lower.hasPrefix("m:") || lower.hasPrefix("o:") || lower.hasPrefix("t:")
            || lower.hasPrefix("m.") || lower.hasPrefix("t.")
    }

    private func hasExplicitPlusOrPhoneSeparator(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("+") || trimmed.contains("-") || trimmed.contains("(")
    }

    private func nonContactNumberReason(forLowerLine lower: String) -> String? {
        if lower.contains("gstin") || lower.contains("gst no") || lower.contains("gst:") || lower.contains("uin") {
            return "GSTIN / Tax ID"
        }
        if lower.contains("pan") || lower.contains("tin") || lower.contains("cst") || lower.contains("vat") {
            return "Tax / PAN ID"
        }
        if lower.contains("ifsc") || lower.contains("a/c") || lower.contains("account no") || lower.contains("bank") || lower.contains("cheque") || lower.contains("chq") {
            return "Bank Account / IFSC"
        }
        if lower.contains("invoice") || lower.contains("inv no") || lower.contains("bill no") || lower.contains("challan") || lower.contains("sr no") {
            return "Invoice / Bill Number"
        }
        if lower.contains("order") || lower.contains("ref") || lower.contains("tracking") || lower.contains("awb") || lower.contains("e-way") || lower.contains("eway") || lower.contains("irn") || lower.contains("ack") {
            return "Order / Reference ID"
        }
        if lower.contains("barcode") || lower.contains("ean") || lower.contains("hsn") || lower.contains("sac") || lower.contains("sku") {
            return "Product / HSN / Barcode"
        }
        if lower.contains("fax") {
            return "Fax Number"
        }
        if lower.contains("aadhar") || lower.contains("aadhaar") || lower.contains("cin") || lower.contains("fssai") || lower.contains("reg no") {
            return "Registration / License ID"
        }
        if lower.contains("date") || lower.contains("dated") {
            return "Date"
        }
        if lower.contains("total") || lower.contains("amount") || lower.contains("rs.") || lower.contains("inr") || lower.contains("mrp") || lower.contains("cgst") || lower.contains("sgst") || lower.contains("igst") {
            return "Amount / Tax Value"
        }
        if lower.contains("pin") || lower.contains("pincode") || lower.contains("zip") {
            return "Pin / Postal Code"
        }
        return nil
    }

    private func validatePhoneCandidate(_ raw: String, hasPhoneHint: Bool) -> PhoneValidationResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isNumber)

        if digits.count < 10 {
            return .rejected("Too short for contact number")
        }
        if digits.count > 13 {
            return .rejected("Too long (likely ID / Barcode)")
        }

        // Reject repeated single digits (e.g. 0000000000, 9999999999) or trivial sequence
        if Set(digits).count <= 2 {
            return .rejected("Invalid repeating digits")
        }
        if digits == "1234567890" || digits == "0123456789" || digits == "9876543210" {
            return .rejected("Placeholder sequence")
        }

        // Reject if it contains a decimal point like an amount (e.g., 123456.78)
        if trimmed.contains(".") && !trimmed.contains("-") && !trimmed.contains(" ") {
            let dotParts = trimmed.split(separator: ".")
            if dotParts.count == 2 && dotParts[1].count == 2 {
                return .rejected("Decimal amount")
            }
        }

        if digits.count == 10 {
            // Standard 10-digit Indian mobile numbers start with 6,7,8,9; toll-free 1800/1860; landline STD starts with 0 (usually 11 digits with 0)
            let firstChar = digits.first
            let startsValidIndianMobile = firstChar == "6" || firstChar == "7" || firstChar == "8" || firstChar == "9"
            let isTollFree = digits.hasPrefix("1800") || digits.hasPrefix("1860")
            if !hasPhoneHint && !startsValidIndianMobile && !isTollFree && !trimmed.hasPrefix("+") && !trimmed.contains("(") {
                return .rejected("Unrecognized non-mobile digits")
            }
            return .valid(digits)
        }

        if trimmed.hasPrefix("+") {
            return .valid("+\(digits)")
        }
        return .valid(digits)
    }

    private func inferPhoneLabel(from sourceLine: String, index: Int) -> String {
        let lower = sourceLine.lowercased()
        if lower.contains("whatsapp") || lower.contains("w/a") { return "WhatsApp" }
        if lower.contains("office") || lower.contains("off") || lower.contains("tel") || lower.contains("desk") || lower.hasPrefix("o:") {
            return "Office"
        }
        if lower.contains("work") { return "Work" }
        if lower.contains("home") || lower.contains("res") { return "Home" }
        if lower.contains("main") || lower.contains("1800") || lower.contains("helpline") { return "Main" }
        return index == 0 ? "Mobile" : "Work"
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

    // MARK: - Labeled Field Extraction (Anchored at Start of Line)

    private func extractLabeledFields(from lines: [String]) -> [FieldSuggestion] {
        var found: [FieldSuggestion] = []

        for (index, line) in lines.enumerated() {
            let nextLine = index + 1 < lines.count ? lines[index + 1] : nil

            if let value = extractValue(
                in: line,
                nextLine: nextLine,
                matchingLabels: Self.explicitPartyLabels,
                requireSeparator: false
            ) ?? extractValue(
                in: line,
                nextLine: nextLine,
                matchingLabels: Self.strictSeparatorPartyLabels,
                requireSeparator: true
            ) {
                let cleaned = stripHonorificsIfNeeded(value)
                if looksLikeHumanName(cleaned) && !hasCompanySuffix(cleaned) {
                    found.append(FieldSuggestion(category: .contactName, value: cleaned, confidence: 0.89, sourceLine: line))
                } else {
                    found.append(FieldSuggestion(category: .partyName, value: value, confidence: 0.94, sourceLine: line))
                }
            }

            if let value = extractValue(
                in: line,
                nextLine: nextLine,
                matchingLabels: Self.contactLabels,
                requireSeparator: false
            ) ?? extractValue(
                in: line,
                nextLine: nextLine,
                matchingLabels: Self.strictSeparatorContactLabels,
                requireSeparator: true
            ) {
                let cleaned = stripHonorificsIfNeeded(value)
                if !cleaned.isEmpty && !hasCompanySuffix(cleaned) {
                    found.append(FieldSuggestion(category: .contactName, value: cleaned, confidence: 0.92, sourceLine: line))
                }
            }

            if let value = extractValue(
                in: line,
                nextLine: nextLine,
                matchingLabels: Self.addressLabels,
                requireSeparator: false,
                stripTrailingContactTokens: false
            ) ?? extractValue(
                in: line,
                nextLine: nextLine,
                matchingLabels: Self.strictSeparatorAddressLabels,
                requireSeparator: true,
                stripTrailingContactTokens: false
            ) {
                let mergedAddress = mergeAddressContinuation(initial: value, lines: lines, startingAfter: index)
                found.append(FieldSuggestion(category: .address, value: mergedAddress, confidence: 0.91, sourceLine: line))
            }

            if let msValue = extractMessersValue(from: line) {
                found.append(FieldSuggestion(category: .partyName, value: msValue, confidence: 0.95, sourceLine: line))
            }

            if let forCompany = extractForSignatureCompany(from: line) {
                found.append(FieldSuggestion(category: .partyName, value: forCompany, confidence: 0.90, sourceLine: line))
            }
        }

        return found
    }

    private func extractValue(
        in line: String,
        nextLine: String?,
        matchingLabels labels: [String],
        requireSeparator: Bool,
        stripTrailingContactTokens: Bool = true
    ) -> String? {
        let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmedLine.lowercased()

        for label in labels {
            let escaped = NSRegularExpression.escapedPattern(for: label)
            let separatorPattern = requireSeparator ? #"\s*[:\-\.]\s*"# : #"\s*[:\-\.]?\s+"#
            let pattern = #"(?i)^"# + escaped + separatorPattern + #"(.+)$"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: trimmedLine, range: NSRange(location: 0, length: (trimmedLine as NSString).length)),
               match.numberOfRanges > 1 {
                let captured = (trimmedLine as NSString).substring(with: match.range(at: 1))
                let cleaned = stripTrailingContactTokens
                    ? cleanCapturedEntity(captured)
                    : captured.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-.|"))
                if !cleaned.isEmpty && !isNoiseLine(cleaned) && !looksLikeContactOrNumericOnly(cleaned) {
                    return cleaned
                }
            }

            let trimmedLower = lower.trimmingCharacters(in: CharacterSet(charactersIn: " :.-"))
            if trimmedLower == label, let next = nextLine {
                let cleaned = stripTrailingContactTokens
                    ? cleanCapturedEntity(next)
                    : next.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-.|"))
                if !cleaned.isEmpty && !isNoiseLine(cleaned) && !looksLikeContactOrNumericOnly(cleaned) {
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
        return cleaned.isEmpty || isNoiseLine(cleaned) ? nil : cleaned
    }

    private func extractForSignatureCompany(from line: String) -> String? {
        let pattern = #"(?i)^for\s+([A-Za-z][A-Za-z0-9\s&\.\-]{2,55})$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line.trimmingCharacters(in: .whitespacesAndNewlines), range: NSRange(location: 0, length: (line.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        let raw = (line.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).substring(with: match.range(at: 1))
        let lower = raw.lowercased()
        let skipPhrases = ["recipient", "transporter", "supplier", "office use", "customer", "details", "inquiry", "more info", "orders"]
        if skipPhrases.contains(where: { lower.contains($0) }) || isNoiseLine(raw) {
            return nil
        }
        let cleaned = cleanCapturedEntity(raw)
        return cleaned.count >= 3 ? cleaned : nil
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
            guard !looksLikeAddressLine(cleaned) else { continue }

            // Check honorifics like "Mr. Anil Suthar"
            if let personFromHonorific = extractNameWithHonorific(from: cleaned) {
                found.append(FieldSuggestion(category: .contactName, value: personFromHonorific, confidence: 0.93, sourceLine: line))
                continue
            }

            // Check same-line role separator: "Anil Suthar - Director" or "Anil Suthar (Proprietor)"
            if let personBeforeRole = extractPersonBeforeRoleOnSameLine(cleaned) {
                found.append(FieldSuggestion(category: .contactName, value: personBeforeRole, confidence: 0.93, sourceLine: line))
                continue
            }

            let isRoleLine = isPureOrDominantRoleLine(cleaned)

            // On business cards, the line right above a role/designation (e.g. "Director", "Proprietor") is usually the Contact Name.
            if isRoleLine && index > 0 {
                let prevCleaned = cleanCapturedEntity(lines[index - 1].text)
                if prevCleaned.count >= 3
                    && !hasCompanySuffix(prevCleaned)
                    && !looksLikeContactOrNumericOnly(prevCleaned)
                    && !isNoiseLine(prevCleaned)
                    && !looksLikeAddressLine(prevCleaned) {
                    found.append(FieldSuggestion(category: .contactName, value: stripHonorificsIfNeeded(prevCleaned), confidence: 0.93, sourceLine: lines[index - 1].text))
                }
                continue
            }

            let relativeHeight = maxHeight > 0 ? item.boundingBox.height / maxHeight : 0
            let heightBonus: Double = relativeHeight >= 0.72 ? 0.10 : (relativeHeight >= 0.50 ? 0.05 : 0.0)

            if hasCompanySuffix(cleaned) {
                let base = index < 8 ? 0.90 : 0.82
                found.append(FieldSuggestion(category: .partyName, value: cleaned, confidence: min(0.98, base + heightBonus), sourceLine: line))
            } else if looksLikeHumanName(cleaned) {
                let base = relativeHeight >= 0.55 ? 0.84 : 0.78
                found.append(FieldSuggestion(category: .contactName, value: cleaned, confidence: min(0.92, base + heightBonus), sourceLine: line))
            } else if index < 5 || relativeHeight >= 0.72 {
                let letterCount = cleaned.filter(\.isLetter).count
                let upperCount = cleaned.filter(\.isUppercase).count
                let isProminentUpperTitle = letterCount >= 4 && (Double(upperCount) / Double(max(letterCount, 1)) > 0.7)
                if isProminentUpperTitle || relativeHeight >= 0.72 {
                    let base = isProminentUpperTitle ? 0.82 : 0.72
                    found.append(FieldSuggestion(category: .partyName, value: cleaned, confidence: min(0.93, base + heightBonus), sourceLine: line))
                }
            }
        }

        return found
    }

    // MARK: - Apple NaturalLanguage & Human Name Tagging

    private func extractNLPAndHumanNames(from lines: [String]) -> [FieldSuggestion] {
        var found: [FieldSuggestion] = []
        let tagger = NLTagger(tagSchemes: [.nameType])

        for (index, line) in lines.prefix(40).enumerated() {
            guard !isNoiseLine(line) && !looksLikeURL(line) && !looksLikeAddressLine(line) else { continue }

            let cleaned = cleanCapturedEntity(line)
            if let honorificName = extractNameWithHonorific(from: cleaned) {
                found.append(FieldSuggestion(category: .contactName, value: honorificName, confidence: 0.91, sourceLine: line))
            } else if looksLikeHumanName(cleaned) && !hasCompanySuffix(cleaned) {
                let conf = index < 15 ? 0.82 : 0.74
                found.append(FieldSuggestion(category: .contactName, value: cleaned, confidence: conf, sourceLine: line))
            }

            tagger.string = line
            let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
            tagger.enumerateTags(in: line.startIndex..<line.endIndex, unit: .word, scheme: .nameType, options: options) { tag, tokenRange in
                guard let tag else { return true }
                let token = String(line[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard token.count >= 3, token.count <= 50, !isNoiseLine(token), !looksLikeAddressLine(token) else { return true }

                switch tag {
                case .personalName:
                    if !hasCompanySuffix(token) {
                        let conf = index < 14 ? 0.86 : 0.76
                        found.append(FieldSuggestion(category: .contactName, value: token, confidence: conf, sourceLine: line))
                    }
                case .organizationName:
                    if !looksLikeHumanName(token) {
                        found.append(FieldSuggestion(category: .partyName, value: token, confidence: 0.81, sourceLine: line))
                    }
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

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            if lower.contains("@") || looksLikeURL(line) || isNoiseLine(line) { continue }
            let range = NSRange(location: 0, length: (line as NSString).length)
            let hasPin = pinRegex?.firstMatch(in: line, range: range) != nil
            let hasAddrWord = Self.addressWords.contains { lower.contains($0) }
            if (hasPin || hasAddrWord) && line.count >= 8 {
                let merged = mergeAddressContinuation(initial: line, lines: lines, startingAfter: index)
                found.append(FieldSuggestion(category: .address, value: merged, confidence: hasPin ? 0.90 : 0.77, sourceLine: line))
            }
        }
        return found
    }

    private func mergeAddressContinuation(initial: String, lines: [String], startingAfter index: Int) -> String {
        var parts = [initial.trimmingCharacters(in: .whitespacesAndNewlines)]
        let pinRegex = try? NSRegularExpression(pattern: #"\b\d{5,6}\b"#)

        for offset in 1...2 {
            guard index + offset < lines.count else { break }
            let next = lines[index + offset].trimmingCharacters(in: .whitespacesAndNewlines)
            let nextLower = next.lowercased()
            let looksLikeContactField = nextLower.contains("@")
                || looksLikeURL(next)
                || hasExplicitPhoneHint(nextLower)
                || nextLower.contains("gstin")
                || matchingBoundaryHeader(next) != nil
                || isNoiseLine(next)
            if looksLikeContactField || next.isEmpty { break }

            let nextRange = NSRange(location: 0, length: (next as NSString).length)
            let nextHasPin = pinRegex?.firstMatch(in: next, range: nextRange) != nil
            let nextHasAddrWord = Self.addressWords.contains { nextLower.contains($0) }
            if nextHasPin || nextHasAddrWord || next.contains(",") || next.count <= 40 {
                parts.append(next)
                if nextHasPin { break }
            } else {
                break
            }
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Auto-Selection Draft Builder & Entity Helpers

    private func buildInitialDraft(from suggestions: [FieldSuggestion]) -> ContactDraft {
        var draft = ContactDraft()

        let phones = suggestions.filter { $0.category == .phone }
        draft.phones = phones.prefix(4).enumerated().map { idx, item in
            let label = inferPhoneLabel(from: item.sourceLine, index: idx)
            return LabeledEntry(label: label, value: item.value, isSelected: true)
        }

        let emails = suggestions.filter { $0.category == .email }
        draft.emails = emails.prefix(3).enumerated().map { _, item in
            LabeledEntry(label: "Work", value: item.value, isSelected: true)
        }

        let bestParty = suggestions.first(where: { $0.category == .partyName })?.value ?? ""
        let bestPerson = suggestions.first(where: {
            $0.category == .contactName && $0.value.lowercased() != bestParty.lowercased()
        })?.value ?? ""

        draft.partyName = bestParty
        draft.contactName = bestPerson
        draft.address = suggestions.first(where: { $0.category == .address })?.value ?? ""

        return draft
    }

    private func extractNameWithHonorific(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        for prefix in Self.honorificPrefixes {
            if lower.hasPrefix(prefix + " ") {
                let name = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if name.count >= 3 && !hasCompanySuffix(name) && !isNoiseLine(name) && !looksLikeContactOrNumericOnly(name) {
                    return name
                }
            }
        }
        return nil
    }

    private func stripHonorificsIfNeeded(_ text: String) -> String {
        extractNameWithHonorific(from: text) ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractPersonBeforeRoleOnSameLine(_ text: String) -> String? {
        let separators = [" - ", " – ", " | ", "(", ","]
        for sep in separators {
            if let range = text.range(of: sep) {
                let left = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(text[range.lowerBound...]).lowercased()
                let rightHasRole = Self.businessCardRoleKeywords.contains { right.contains($0) }
                if rightHasRole && left.count >= 3 && !hasCompanySuffix(left) && !isNoiseLine(left) && !looksLikeContactOrNumericOnly(left) {
                    return stripHonorificsIfNeeded(left)
                }
            }
        }
        return nil
    }

    private func isPureOrDominantRoleLine(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .:-()"))
        return Self.businessCardRoleKeywords.contains { lower == $0 || lower.hasPrefix($0 + " ") || lower.hasSuffix(" " + $0) }
    }

    private func hasCompanySuffix(_ text: String) -> Bool {
        let lower = text.lowercased()
        return Self.partySuffixKeywords.contains { keyword in
            lower.range(of: #"\b"# + NSRegularExpression.escapedPattern(for: keyword) + #"\b"#, options: .regularExpression) != nil
                || lower.contains(keyword)
        }
    }

    private func looksLikeHumanName(_ text: String) -> Bool {
        let cleaned = stripHonorificsIfNeeded(text)
        guard !cleaned.isEmpty, cleaned.count >= 4, cleaned.count <= 40 else { return false }
        if cleaned.contains(where: \.isNumber) || cleaned.contains("@") || cleaned.contains(",") || cleaned.contains("/") {
            return false
        }
        if hasCompanySuffix(cleaned) || isNoiseLine(cleaned) || looksLikeAddressLine(cleaned) || isPureOrDominantRoleLine(cleaned) {
            return false
        }
        let words = cleaned.split(separator: " ").map(String.init)
        guard words.count >= 2 && words.count <= 4 else { return false }
        let nonNameWords: Set<String> = [
            "for", "and", "the", "with", "from", "to", "bill", "tax", "invoice",
            "office", "shop", "sales", "service", "services", "call", "email",
            "phone", "mobile", "whatsapp", "address", "gstin", "bank", "india",
            "best", "quality", "original", "welcome", "deals", "deal", "all", "types"
        ]
        for word in words {
            let bare = word.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if nonNameWords.contains(bare.lowercased()) { return false }
            if bare.isEmpty || bare.count > 16 { return false }
            if !bare.allSatisfy(\.isLetter) { return false }
        }
        return true
    }

    private func looksLikeAddressLine(_ text: String) -> Bool {
        let lower = text.lowercased()
        if Self.addressWords.contains(where: { lower.contains($0) }) { return true }
        if text.range(of: #"\b\d{6}\b"#, options: .regularExpression) != nil { return true }
        return false
    }

    private func cleanCapturedEntity(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-.|"))
        if let range = text.range(of: #"(?i)\b(ph|mob|tel|email|e-mail|gstin|www\.|http)\b.*$"#, options: .regularExpression) {
            text = String(text[..<range.lowerBound])
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-.|"))
    }

    private func isNoiseLine(_ line: String) -> Bool {
        let lower = line.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.noiseLineKeywords.contains { keyword in
            lower == keyword
                || lower.hasPrefix(keyword + ":")
                || lower.hasPrefix(keyword + " ")
                || lower.contains(" " + keyword)
        }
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
