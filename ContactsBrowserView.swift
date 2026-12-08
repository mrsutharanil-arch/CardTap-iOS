import SwiftUI

struct ContactsBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var permissionManager: PermissionManager

    @State private var searchText = ""
    @State private var contacts: [ExistingContactMatch] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let contactsService = ContactsService()

    var body: some View {
        NavigationStack {
            Group {
                if !permissionManager.contactsState.isUsable {
                    VStack(spacing: 16) {
                        Image(systemName: "person.crop.circle.badge.exclamationmark")
                            .font(.system(size: 48))
                            .foregroundColor(.orange)
                        Text("Contacts Read Permission Required")
                            .font(.headline)
                        Text("Allow Contacts access so the app can read saved contacts and check duplicates before adding.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)

                        Button("Allow Contacts Access") {
                            Task {
                                if await permissionManager.requestContactsPermission() {
                                    await loadContacts()
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)

                        if permissionManager.contactsState == .denied {
                            Button("Open iPhone Settings") {
                                permissionManager.openAppSettings()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding()
                } else if isLoading && contacts.isEmpty {
                    ProgressView("Loading iPhone Contacts...")
                } else if let errorMessage {
                    VStack(spacing: 12) {
                        Text(errorMessage)
                            .foregroundColor(.secondary)
                        Button("Retry") {
                            Task { await loadContacts() }
                        }
                    }
                } else if contacts.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "person.2.slash")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text(searchText.isEmpty ? "No contacts found." : "No contacts match \"\(searchText)\".")
                            .foregroundColor(.secondary)
                    }
                } else {
                    List(contacts) { contact in
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(contact.partyOrName.isEmpty ? "Unnamed Contact" : contact.partyOrName)
                                    .font(.headline)

                                if !contact.contactName.isEmpty && contact.contactName != contact.partyOrName {
                                    Text(contact.contactName)
                                        .font(.subheadline)
                                        .foregroundColor(.secondary)
                                }

                                if !contact.phones.isEmpty {
                                    Label(contact.phones.joined(separator: " • "), systemImage: "phone.fill")
                                        .font(.caption)
                                        .foregroundColor(.green)
                                }

                                if !contact.emails.isEmpty {
                                    Label(contact.emails.joined(separator: " • "), systemImage: "envelope.fill")
                                        .font(.caption)
                                        .foregroundColor(.purple)
                                }

                                if !contact.address.isEmpty {
                                    Label(contact.address, systemImage: "mappin.and.ellipse")
                                        .font(.caption)
                                        .foregroundColor(.orange)
                                        .lineLimit(2)
                                }
                            }

                            Spacer()

                            if contact.phones.count == 1, let phone = contact.phones.first,
                               WhatsAppService.normalizedWhatsAppDigits(from: phone) != nil {
                                Button {
                                    _ = WhatsAppService.openChat(phone: phone)
                                } label: {
                                    Image(systemName: "message.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.white)
                                        .padding(9)
                                        .background(Color.green, in: Circle())
                                }
                                .buttonStyle(.plain)
                            } else if contact.phones.count > 1 {
                                Menu {
                                    ForEach(contact.phones, id: \.self) { phone in
                                        if WhatsAppService.normalizedWhatsAppDigits(from: phone) != nil {
                                            Button("WhatsApp \(phone)") {
                                                _ = WhatsAppService.openChat(phone: phone)
                                            }
                                        }
                                    }
                                } label: {
                                    Image(systemName: "message.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.white)
                                        .padding(9)
                                        .background(Color.green, in: Circle())
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .navigationTitle("Saved iPhone Contacts")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search party, number, email, or address")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if permissionManager.contactsState.isUsable {
                    await loadContacts()
                }
            }
            .onChange(of: searchText) { _ in
                Task { await loadContacts() }
            }
        }
    }

    private func loadContacts() async {
        isLoading = true
        errorMessage = nil
        do {
            contacts = try await contactsService.fetchContacts(matching: searchText)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
