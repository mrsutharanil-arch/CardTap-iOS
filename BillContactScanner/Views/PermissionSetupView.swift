import SwiftUI

struct PermissionSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var permissionManager: PermissionManager
    @EnvironmentObject private var geminiConfig: GeminiConfigStore

    @State private var showGeminiSetup = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    permissionRow(
                        icon: "camera.fill",
                        iconColor: .blue,
                        title: "iPhone Camera",
                        subtitle: "Scan any document or card to extract Party Name, Number, Email, and Address.",
                        state: permissionManager.cameraState
                    ) {
                        Task { _ = await permissionManager.requestCameraPermission() }
                    }

                    permissionRow(
                        icon: "person.2.fill",
                        iconColor: .green,
                        title: "Contacts (Read & Write)",
                        subtitle: "Check existing contacts for duplicates and save new contacts.",
                        state: permissionManager.contactsState
                    ) {
                        Task { _ = await permissionManager.requestContactsPermission() }
                    }
                } header: {
                    Text("Required Permissions")
                } footer: {
                    Text("On-device OCR always runs privately on your iPhone. When Google Gemini AI is attached, scans use your own Gemini API key for enhanced multi-contact detection.")
                }

                Section {
                    Button {
                        showGeminiSetup = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.title3)
                                .foregroundColor(.white)
                                .frame(width: 40, height: 40)
                                .background(Color.indigo, in: RoundedRectangle(cornerRadius: 10))

                            VStack(alignment: .leading, spacing: 3) {
                                Text("Google Gemini AI Setup")
                                    .font(.headline)
                                    .foregroundColor(.primary)
                                Text(geminiConfig.isConfiguredAndReady
                                     ? "Connected (\(geminiConfig.selectedModel))"
                                     : "Step-by-step guide to attach your Gemini API key")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Spacer()

                            Text(geminiConfig.isConfiguredAndReady ? "Active" : "Setup")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(geminiConfig.isConfiguredAndReady ? .green : .indigo)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background((geminiConfig.isConfiguredAndReady ? Color.green : Color.indigo).opacity(0.14), in: Capsule())
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("AI Extraction")
                }

                Section {
                    Button {
                        Task { await permissionManager.requestAllPermissions() }
                    } label: {
                        Label("Enable All Permissions", systemImage: "checkmark.shield.fill")
                            .frame(maxWidth: .infinity, alignment: .center)
                            .fontWeight(.semibold)
                    }

                    if permissionManager.cameraState == .denied || permissionManager.contactsState == .denied {
                        Button {
                            permissionManager.openAppSettings()
                        } label: {
                            Label("Open iPhone Settings", systemImage: "gear")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                }
            }
            .navigationTitle("Permissions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                permissionManager.refreshStatuses()
            }
            .sheet(isPresented: $showGeminiSetup) {
                GeminiSetupView()
            }
        }
    }

    private func permissionRow(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        state: PermissionState,
        onEnable: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(.white)
                .frame(width: 40, height: 40)
                .background(iconColor, in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if state.isUsable {
                Text(state.badgeText)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.green.opacity(0.14), in: Capsule())
            } else if state == .denied {
                Button("Settings") {
                    permissionManager.openAppSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button("Allow") {
                    onEnable()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }
}
