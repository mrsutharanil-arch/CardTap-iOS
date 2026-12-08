import SwiftUI
import UIKit

struct SuggestionReviewSheet: View {
    let result: ScannedDocumentResult
    let onSaved: (SavedScanRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var permissionManager: PermissionManager

    @State private var draft: ContactDraft
    @State private var existingMatches: [ExistingContactMatch] = []
    @State private var selectedMergeTargetId: String?
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var showSuccessBanner = false
    @State private var showRawLines = false
    @State private var linePendingAssignment: String?
    @State private var whatsAppComposerPhone: String?
    @State private var whatsAppDraftText = ""

    private let contactsService = ContactsService()
    private static let phoneLabelOptions = ["Mobile", "WhatsApp", "Office", "Work", "Home", "Main", "Other"]

    init(result: ScannedDocumentResult, onSaved: @escaping (SavedScanRecord) -> Void) {
        self.result = result
        self.onSaved = onSaved
        _draft = State(initialValue: result.initialDraft)
    }

    var body: some View {
        NavigationStack {
            Form {
                if showSuccessBanner {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title2)
                                .foregroundColor(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Saved to iPhone Contacts")
                                    .font(.headline)
                                Text(draft.displayPreviewName)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if !existingMatches.isEmpty {
                    existingMatchSection
                }

                if !permissionManager.contactsState.isUsable {
                    contactsPermissionPromptSection
                }

                quickSuggestionsSection
                partyAndNameSection
                phonesSection
                emailsSection
                addressSection
                rawTextLinesSection
            }
            .navigationTitle("Auto-Selected Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selectedMergeTargetId == nil ? "Save" : "Update") {
                        Task { await performSave() }
                    }
                    .fontWeight(.semibold)
                    .disabled(isSaving || !draft.hasMinimumSavableData)
                }
            }
            .task {
                await refreshDuplicateCheck()
            }
            .onChange(of: draft.phones) { _ in
                Task { await refreshDuplicateCheck() }
            }
            .onChange(of: draft.emails) { _ in
                Task { await refreshDuplicateCheck() }
            }
            .onChange(of: draft.partyName) { _ in
                Task { await refreshDuplicateCheck() }
            }
            .alert("Could Not Save", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) {
                if permissionManager.contactsState == .denied {
                    Button("Open Settings") { permissionManager.openAppSettings() }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
            .confirmationDialog(
                "Use Line As...",
                isPresented: Binding(
                    get: { linePendingAssignment != nil },
                    set: { if !$0 { linePendingAssignment = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let line = linePendingAssignment {
                    Button("Party Name") { draft.partyName = line }
                    Button("Contact Name") { draft.contactName = line }
                    Button("Contact Number") { addPhoneIfNew(line) }
                    Button("Email Address") { addEmailIfNew(line) }
                    Button("Address") { draft.address = line }
                    Button("Cancel", role: .cancel) {}
                }
            } message: {
                Text(linePendingAssignment ?? "")
            }
            .safeAreaInset(edge: .bottom) {
                saveBottomBar
            }
            .sheet(isPresented: Binding(
                get: { whatsAppComposerPhone != nil },
                set: { if !$0 { whatsAppComposerPhone = nil } }
            )) {
                whatsAppComposerSheet
            }
        }
    }

    // MARK: - Sections

    private var contactsPermissionPromptSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Contacts Access Needed", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.orange)
                Text("Allow Contacts read & write access to check duplicates and save this contact.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack {
                    Button("Allow Contacts") {
                        Task {
                            _ = await permissionManager.requestContactsPermission()
                            await refreshDuplicateCheck()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    if permissionManager.contactsState == .denied {
                        Button("Open Settings") {
                            permissionManager.openAppSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var existingMatchSection: some View {
        Section {
            ForEach(existingMatches) { match in
                let isSelected = selectedMergeTargetId == match.id
                Button {
                    selectedMergeTargetId = isSelected ? nil : match.id
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "person.crop.circle.badge.checkmark")
                            .foregroundColor(isSelected ? .blue : .orange)
                            .font(.title3)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(match.partyOrName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.primary)
                            Text(match.matchReason)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.orange)
                            if let phone = match.phones.first {
                                Text(phone)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Spacer()

                        Text(isSelected ? "Will Merge" : "Tap to Merge")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(isSelected ? .blue : .secondary)
                    }
                }
            }
        } header: {
            Text("Already in iPhone Contacts")
        } footer: {
            Text("Tap an existing contact above to update/merge, or leave unselected to save as a new contact.")
        }
    }

    private var quickSuggestionsSection: some View {
        Section {
            if result.suggestions.isEmpty {
                Text("No fields auto-detected. Expand 'Scanned Lines' below to tap any line.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    suggestionChipRow(
                        title: "Party Name",
                        items: result.suggestions(for: .partyName),
                        tint: .indigo,
                        isSelected: { val in
                            draft.partyName.caseInsensitiveCompare(val) == .orderedSame
                        }
                    ) { value in
                        draft.partyName = value
                    }

                    suggestionChipRow(
                        title: "Contact Name",
                        items: result.suggestions(for: .contactName),
                        tint: .blue,
                        isSelected: { val in
                            draft.contactName.caseInsensitiveCompare(val) == .orderedSame
                        }
                    ) { value in
                        draft.contactName = value
                    }

                    suggestionChipRow(
                        title: "Contact Numbers",
                        items: result.suggestions(for: .phone),
                        tint: .green,
                        isSelected: { val in
                            let digits = ContactsService.lastTenDigits(val)
                            return draft.phones.contains {
                                $0.isSelected && !digits.isEmpty && ContactsService.lastTenDigits($0.value) == digits
                            }
                        }
                    ) { value in
                        toggleOrAddPhone(value)
                    }

                    suggestionChipRow(
                        title: "Email Addresses",
                        items: result.suggestions(for: .email),
                        tint: .purple,
                        isSelected: { val in
                            draft.emails.contains {
                                $0.isSelected && $0.value.caseInsensitiveCompare(val) == .orderedSame
                            }
                        }
                    ) { value in
                        toggleOrAddEmail(value)
                    }

                    suggestionChipRow(
                        title: "Address",
                        items: result.suggestions(for: .address),
                        tint: .orange,
                        isSelected: { val in
                            draft.address.caseInsensitiveCompare(val) == .orderedSame
                        }
                    ) { value in
                        draft.address = value
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            HStack {
                Text("Auto-Selected Suggestions")
                Spacer()
                if !result.suggestions.isEmpty {
                    Button("Auto-Select Best") {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        draft = result.initialDraft
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
                }
            }
        }
    }

    @ViewBuilder
    private func suggestionChipRow(
        title: String,
        items: [FieldSuggestion],
        tint: Color,
        isSelected: @escaping (String) -> Bool,
        onTap: @escaping (String) -> Void
    ) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(items) { item in
                            let selected = isSelected(item.value)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                onTap(item.value)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : item.category.systemImage)
                                        .font(.caption2)
                                    Text(item.value)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    selected ? tint : tint.opacity(0.14),
                                    in: Capsule()
                                )
                                .foregroundColor(selected ? .white : tint)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var partyAndNameSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Party Name (Important)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.indigo)
                TextField("Enter Party / Business Name", text: $draft.partyName)
                    .textContentType(.organizationName)
                    .font(.body.weight(.medium))
            }

            TextField("Contact Person Name (Optional)", text: $draft.contactName)
                .textContentType(.name)
        } header: {
            Text("Party & Contact Name")
        }
    }

    private var phonesSection: some View {
        Section {
            ForEach(Array(draft.phones.enumerated()), id: \.element.id) { index, entry in
                HStack(spacing: 8) {
                    Button {
                        draft.phones[index].isSelected.toggle()
                    } label: {
                        Image(systemName: entry.isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(entry.isSelected ? .green : .secondary)
                    }
                    .buttonStyle(.plain)

                    Menu {
                        ForEach(Self.phoneLabelOptions, id: \.self) { label in
                            Button {
                                draft.phones[index].label = label
                            } label: {
                                HStack {
                                    Text(label)
                                    if entry.label == label {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(entry.label)
                                .font(.caption.weight(.semibold))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.12), in: Capsule())
                        .foregroundColor(.green)
                    }

                    TextField("Contact Number", text: $draft.phones[index].value)
                        .keyboardType(.phonePad)

                    if WhatsAppService.normalizedWhatsAppDigits(from: entry.value) != nil {
                        Button {
                            openDirectWhatsApp(phone: entry.value)
                        } label: {
                            Image(systemName: "message.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(6)
                                .background(Color.green, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Send WhatsApp Message")
                    }

                    Menu {
                        if WhatsAppService.normalizedWhatsAppDigits(from: entry.value) != nil {
                            Button {
                                openDirectWhatsApp(phone: entry.value)
                            } label: {
                                Label("Send WhatsApp Direct", systemImage: "message.fill")
                            }

                            Button {
                                openWhatsAppComposer(phone: entry.value)
                            } label: {
                                Label("Write WhatsApp Message...", systemImage: "square.and.pencil")
                            }

                            Divider()
                        }

                        if index > 0 {
                            Button {
                                makePrimaryPhone(at: index)
                            } label: {
                                Label("Set as Primary Number", systemImage: "star.fill")
                            }
                        }

                        Button {
                            toggleIndiaCountryCode(at: index)
                        } label: {
                            let hasCode = entry.value.trimmingCharacters(in: .whitespaces).hasPrefix("+91")
                            Label(hasCode ? "Remove +91 Prefix" : "Add +91 Prefix", systemImage: "globe")
                        }

                        Button {
                            duplicatePhoneRow(at: index)
                        } label: {
                            Label("Add Another Copy", systemImage: "plus.square.on.square")
                        }

                        Button(role: .destructive) {
                            draft.phones.remove(at: index)
                        } label: {
                            Label("Remove Number", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.body)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                draft.phones.remove(atOffsets: offsets)
            }

            HStack(spacing: 12) {
                Button {
                    let nextLabel = draft.phones.isEmpty ? "Mobile" : "Work"
                    draft.phones.append(LabeledEntry(label: nextLabel, value: "", isSelected: true))
                } label: {
                    Label("Add Number", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.borderless)

                Spacer()

                Menu {
                    Button("Add Mobile") {
                        draft.phones.append(LabeledEntry(label: "Mobile", value: "", isSelected: true))
                    }
                    Button("Add WhatsApp") {
                        draft.phones.append(LabeledEntry(label: "WhatsApp", value: "", isSelected: true))
                    }
                    Button("Add Office / Work") {
                        draft.phones.append(LabeledEntry(label: "Office", value: "", isSelected: true))
                    }
                    Button("Add Home") {
                        draft.phones.append(LabeledEntry(label: "Home", value: "", isSelected: true))
                    }
                    if let clip = UIPasteboard.general.string,
                       clip.filter(\.isNumber).count >= 7 {
                        Divider()
                        Button("Paste Number (\(clip.trimmingCharacters(in: .whitespacesAndNewlines)))") {
                            addPhoneIfNew(clip.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    }
                } label: {
                    Label("Add Option", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.medium))
                }
            }
        } header: {
            Text("Contact Number")
        } footer: {
            Text("Tap the label pill to switch Mobile / WhatsApp / Office / Home, or tap ... for +91 prefix and Primary options.")
        }
    }

    private var emailsSection: some View {
        Section {
            ForEach($draft.emails) { $entry in
                HStack(spacing: 10) {
                    Button {
                        entry.isSelected.toggle()
                    } label: {
                        Image(systemName: entry.isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(entry.isSelected ? .purple : .secondary)
                    }
                    .buttonStyle(.plain)

                    TextField("Email Address", text: $entry.value)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .onDelete { offsets in
                draft.emails.remove(atOffsets: offsets)
            }

            Button {
                draft.emails.append(LabeledEntry(label: "Work", value: "", isSelected: true))
            } label: {
                Label("Add Email Address", systemImage: "plus.circle.fill")
                    .font(.subheadline)
            }
        } header: {
            Text("Email Address")
        }
    }

    private var addressSection: some View {
        Section {
            TextField("Address", text: $draft.address, axis: .vertical)
                .lineLimit(2...5)
                .textContentType(.fullStreetAddress)
        } header: {
            Text("Address")
        }
    }

    private var rawTextLinesSection: some View {
        Section {
            DisclosureGroup("Scanned Lines (\(result.lines.count))", isExpanded: $showRawLines) {
                ForEach(Array(result.lines.enumerated()), id: \.offset) { _, line in
                    Button {
                        linePendingAssignment = line
                    } label: {
                        HStack {
                            Text(line)
                                .font(.caption)
                                .foregroundColor(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "plus.circle")
                                .font(.caption)
                                .foregroundColor(.accentColor)
                        }
                    }
                }
            }
        } footer: {
            Text("Tap any line above to set it as Party Name, Contact Name, Number, Email, or Address.")
        }
    }

    private var primaryWhatsAppPhone: String? {
        draft.phones
            .first { $0.isSelected && WhatsAppService.normalizedWhatsAppDigits(from: $0.value) != nil }?
            .value
            ?? draft.phones.first { WhatsAppService.normalizedWhatsAppDigits(from: $0.value) != nil }?.value
    }

    private var saveBottomBar: some View {
        HStack(spacing: 10) {
            if let phone = primaryWhatsAppPhone {
                Menu {
                    Button {
                        openDirectWhatsApp(phone: phone)
                    } label: {
                        Label("Open WhatsApp Chat", systemImage: "message.fill")
                    }
                    Button {
                        openWhatsAppComposer(phone: phone)
                    } label: {
                        Label("Write Message & Send...", systemImage: "square.and.pencil")
                    }
                    Button {
                        Task { await performSave(openWhatsAppPhone: phone) }
                    } label: {
                        Label("Save & Open WhatsApp", systemImage: "checkmark.message.fill")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "message.fill")
                        Text("WhatsApp")
                            .fontWeight(.semibold)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                } primaryAction: {
                    openDirectWhatsApp(phone: phone)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }

            Button {
                Task { await performSave() }
            } label: {
                HStack {
                    if isSaving {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: selectedMergeTargetId == nil ? "person.crop.circle.badge.plus" : "arrow.triangle.merge")
                    }
                    Text(selectedMergeTargetId == nil ? "Save Contact" : "Update Contact")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSaving || !draft.hasMinimumSavableData)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var whatsAppComposerSheet: some View {
        NavigationStack {
            Form {
                if let phone = whatsAppComposerPhone {
                    Section("To") {
                        Text(draft.displayPreviewName)
                            .font(.headline)
                        Text(phone)
                            .font(.subheadline)
                            .foregroundColor(.green)
                    }

                    Section("Message") {
                        TextField("Type WhatsApp message...", text: $whatsAppDraftText, axis: .vertical)
                            .lineLimit(3...6)
                    }

                    Section {
                        Button {
                            let text = whatsAppDraftText
                            whatsAppComposerPhone = nil
                            openDirectWhatsApp(phone: phone, message: text)
                        } label: {
                            Label("Send on WhatsApp", systemImage: "paperplane.fill")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .tint(.green)
                    }
                }
            }
            .navigationTitle("WhatsApp Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        whatsAppComposerPhone = nil
                    }
                }
            }
        }
    }

    // MARK: - Helpers & Actions

    private func addPhoneIfNew(_ number: String) {
        let digits = ContactsService.lastTenDigits(number)
        if let idx = draft.phones.firstIndex(where: { ContactsService.lastTenDigits($0.value) == digits && !digits.isEmpty }) {
            draft.phones[idx].isSelected = true
        } else {
            let label = draft.phones.isEmpty ? "Mobile" : "Work"
            draft.phones.append(LabeledEntry(label: label, value: number, isSelected: true))
        }
    }

    private func toggleOrAddPhone(_ number: String) {
        let digits = ContactsService.lastTenDigits(number)
        if let idx = draft.phones.firstIndex(where: { ContactsService.lastTenDigits($0.value) == digits && !digits.isEmpty }) {
            draft.phones[idx].isSelected.toggle()
        } else {
            let label = draft.phones.isEmpty ? "Mobile" : "Work"
            draft.phones.append(LabeledEntry(label: label, value: number, isSelected: true))
        }
    }

    private func addEmailIfNew(_ email: String) {
        let lower = email.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = draft.emails.firstIndex(where: { $0.value.lowercased() == lower }) {
            draft.emails[idx].isSelected = true
        } else {
            draft.emails.append(LabeledEntry(label: "Work", value: lower, isSelected: true))
        }
    }

    private func toggleOrAddEmail(_ email: String) {
        let lower = email.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = draft.emails.firstIndex(where: { $0.value.lowercased() == lower }) {
            draft.emails[idx].isSelected.toggle()
        } else {
            draft.emails.append(LabeledEntry(label: "Work", value: lower, isSelected: true))
        }
    }

    private func makePrimaryPhone(at index: Int) {
        guard draft.phones.indices.contains(index), index > 0 else { return }
        var item = draft.phones.remove(at: index)
        item.isSelected = true
        item.label = "Main"
        draft.phones.insert(item, at: 0)
    }

    private func toggleIndiaCountryCode(at index: Int) {
        guard draft.phones.indices.contains(index) else { return }
        let current = draft.phones[index].value.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.hasPrefix("+91") {
            let stripped = current.dropFirst(3).trimmingCharacters(in: .whitespacesAndNewlines)
            draft.phones[index].value = String(stripped)
        } else {
            let digits = ContactsService.lastTenDigits(current)
            if digits.count == 10 {
                draft.phones[index].value = "+91 \(digits)"
            } else if !current.isEmpty {
                draft.phones[index].value = "+91 \(current)"
            }
        }
    }

    private func duplicatePhoneRow(at index: Int) {
        guard draft.phones.indices.contains(index) else { return }
        let source = draft.phones[index]
        let copy = LabeledEntry(label: "WhatsApp", value: source.value, isSelected: true)
        draft.phones.insert(copy, at: index + 1)
    }

    private func openDirectWhatsApp(phone: String, message: String = "") {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if !WhatsAppService.openChat(phone: phone, message: message) {
            saveError = "Please enter a valid 10-digit phone number to open WhatsApp."
        }
    }

    private func openWhatsAppComposer(phone: String) {
        let name = draft.displayPreviewName
        whatsAppDraftText = name == "New Contact" ? "Hello!" : "Hello \(name),"
        whatsAppComposerPhone = phone
    }

    private func refreshDuplicateCheck() async {
        existingMatches = await contactsService.findMatchingContacts(for: draft)
    }

    private func performSave(openWhatsAppPhone: String? = nil) async {
        isSaving = true
        defer { isSaving = false }

        if !permissionManager.contactsState.isUsable {
            let granted = await permissionManager.requestContactsPermission()
            if !granted {
                saveError = ContactsServiceError.permissionDenied.localizedDescription
                return
            }
        }

        do {
            let actionText: String
            if let targetId = selectedMergeTargetId {
                try await contactsService.updateExistingContact(identifier: targetId, with: draft)
                actionText = "Updated"
            } else {
                _ = try await contactsService.saveNewContact(draft: draft)
                actionText = "Saved"
            }

            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showSuccessBanner = true

            let record = SavedScanRecord(
                partyName: draft.partyName,
                contactName: draft.contactName,
                primaryPhone: draft.phones.first(where: \.isSelected)?.value ?? "",
                primaryEmail: draft.emails.first(where: \.isSelected)?.value ?? "",
                address: draft.address,
                actionTaken: actionText
            )
            onSaved(record)

            try? await Task.sleep(nanoseconds: 700_000_000)
            dismiss()
            if let openWhatsAppPhone {
                _ = WhatsAppService.openChat(phone: openWhatsAppPhone)
            }
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            saveError = error.localizedDescription
        }
    }
}
