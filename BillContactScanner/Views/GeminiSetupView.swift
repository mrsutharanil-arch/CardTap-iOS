import SwiftUI
import UIKit

struct GeminiSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var geminiConfig: GeminiConfigStore

    @State private var draftKey: String = ""
    @State private var showKeyPlaintext = false
    @State private var isTestingConnection = false
    @State private var isRefreshingModels = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded: Bool?

    private let geminiService = GeminiContactService()

    var body: some View {
        NavigationStack {
            Form {
                statusBannerSection
                step1GetKeySection
                step2AttachKeySection
                step3ModelSettingsSection
                step4TestConnectionSection
                step5CapabilitiesSection
            }
            .navigationTitle("Google Gemini AI Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        saveDraftKeyIfChanged()
                        dismiss()
                    }
                }
            }
            .onAppear {
                draftKey = geminiConfig.apiKey
            }
        }
    }

    // MARK: - Sections

    private var statusBannerSection: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: geminiConfig.isConfiguredAndReady ? "sparkles" : "sparkle.magnifyingglass")
                    .font(.title2.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(width: 46, height: 46)
                    .background(
                        LinearGradient(
                            colors: geminiConfig.isConfiguredAndReady ? [.indigo, .purple] : [.orange, .pink],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 12)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(geminiConfig.isConfiguredAndReady ? "Gemini AI Attached & Active" : (geminiConfig.hasAPIKey ? "Gemini AI Paused" : "Gemini AI Not Attached"))
                        .font(.headline)
                    Text(geminiConfig.isConfiguredAndReady
                         ? "Model: \(geminiConfig.selectedModel) • Key: \(geminiConfig.maskedKeyPreview)"
                         : "Follow Steps 1–4 below to connect Google Gemini AI.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var step1GetKeySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                stepHeader(number: 1, title: "Create a Free Gemini API Key", color: .blue)
                Text("1. Open Google AI Studio and sign in with your Google account.\n2. Tap \"Create API key\" and copy the generated key (starts with AIza...).")
                    .font(.caption)
                    .foregroundColor(.secondary)

                if let url = URL(string: "https://aistudio.google.com/apikey") {
                    Link(destination: url) {
                        Label("Open Google AI Studio", systemImage: "safari.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var step2AttachKeySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                stepHeader(number: 2, title: "Attach API Key in CardTap", color: .indigo)

                HStack(spacing: 8) {
                    Group {
                        if showKeyPlaintext {
                            TextField("Paste Gemini API Key (AIza...)", text: $draftKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("Paste Gemini API Key (AIza...)", text: $draftKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                    .font(.subheadline)
                    .padding(10)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))

                    Button {
                        showKeyPlaintext.toggle()
                    } label: {
                        Image(systemName: showKeyPlaintext ? "eye.slash.fill" : "eye.fill")
                            .foregroundColor(.secondary)
                            .padding(8)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 10) {
                    Button {
                        if let clip = UIPasteboard.general.string {
                            let trimmed = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                            draftKey = trimmed
                            geminiConfig.attachAPIKey(trimmed)
                            testStatusMessage = "Key attached from clipboard. Tap Test Connection in Step 4."
                            testSucceeded = nil
                        }
                    } label: {
                        Label("Paste Key", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                    Button {
                        saveDraftKeyIfChanged()
                        testStatusMessage = geminiConfig.hasAPIKey ? "API key saved securely in iPhone Keychain." : "Enter an API key first."
                        testSucceeded = geminiConfig.hasAPIKey ? true : false
                    } label: {
                        Label("Save Key", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer()

                    if geminiConfig.hasAPIKey || !draftKey.isEmpty {
                        Button(role: .destructive) {
                            draftKey = ""
                            geminiConfig.clearAPIKey()
                            testStatusMessage = nil
                            testSucceeded = nil
                        } label: {
                            Text("Remove")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(.vertical, 4)
        } footer: {
            Text("Your API key is stored securely on your iPhone in Apple Keychain and sent only to Google Gemini API.")
        }
    }

    private var step3ModelSettingsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                stepHeader(number: 3, title: "Configure AI Detection", color: .purple)

                Toggle("Use Google Gemini AI for Scans", isOn: $geminiConfig.isEnabled)

                Picker("Gemini Model", selection: $geminiConfig.selectedModel) {
                    ForEach(geminiConfig.availableModels, id: \.self) { model in
                        Text(model).tag(model)
                    }
                }

                Toggle("Send Document Photo (Vision AI)", isOn: $geminiConfig.sendImageToGemini)

                Button {
                    Task { await refreshModels() }
                } label: {
                    HStack(spacing: 6) {
                        if isRefreshingModels {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Refresh Available Models")
                            .font(.caption.weight(.semibold))
                    }
                }
                .disabled(isRefreshingModels || !hasUsableDraftOrSavedKey)
            }
            .padding(.vertical, 4)
        } footer: {
            Text("Vision AI sends a compressed photo + OCR text so Gemini can accurately read cards, letterheads, tables, and multiple contacts.")
        }
    }

    private var step4TestConnectionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                stepHeader(number: 4, title: "Verify & Test Connection", color: .green)

                Button {
                    Task { await runConnectionTest() }
                } label: {
                    HStack {
                        if isTestingConnection {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "bolt.fill")
                        }
                        Text(isTestingConnection ? "Testing Gemini AI..." : "Test Gemini Connection")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .disabled(isTestingConnection || !hasUsableDraftOrSavedKey)

                if let message = testStatusMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: testSucceeded == true ? "checkmark.circle.fill" : (testSucceeded == false ? "exclamationmark.triangle.fill" : "info.circle.fill"))
                            .foregroundColor(testSucceeded == true ? .green : (testSucceeded == false ? .red : .blue))
                        Text(message)
                            .font(.caption)
                            .foregroundColor(testSucceeded == true ? .green : (testSucceeded == false ? .red : .secondary))
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var step5CapabilitiesSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                stepHeader(number: 5, title: "What Gemini AI Auto-Finds", color: .teal)

                capabilityRow(icon: "person.fill", color: .blue, text: "Real Person Name & Company/Party Name (ignores invoice titles like 'Tax Invoice')")
                capabilityRow(icon: "phone.fill", color: .green, text: "Valid Contact Numbers only — filters & describes non-contact numbers (Invoice No, GSTIN, Bank A/C, Pin Code)")
                capabilityRow(icon: "envelope.fill", color: .purple, text: "Email Addresses & Relative Physical Address per contact")
                capabilityRow(icon: "person.3.fill", color: .indigo, text: "Total Contacts Found count + full interactive list with 1-tap Save All")
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Helpers

    private var hasUsableDraftOrSavedKey: Bool {
        !effectiveKey.isEmpty
    }

    private var effectiveKey: String {
        let trimmedDraft = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedDraft.isEmpty ? geminiConfig.trimmedAPIKey : trimmedDraft
    }

    private func saveDraftKeyIfChanged() {
        let trimmed = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != geminiConfig.trimmedAPIKey {
            geminiConfig.attachAPIKey(trimmed)
        }
    }

    private func stepHeader(number: Int, title: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Text("STEP \(number)")
                .font(.caption2.weight(.bold))
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(color, in: Capsule())
            Text(title)
                .font(.subheadline.weight(.bold))
        }
    }

    private func capabilityRow(icon: String, color: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundColor(color)
                .frame(width: 20)
                .padding(.top, 2)
            Text(text)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private func runConnectionTest() async {
        saveDraftKeyIfChanged()
        isTestingConnection = true
        defer { isTestingConnection = false }

        do {
            let status = try await geminiService.testConnection(
                apiKey: effectiveKey,
                model: geminiConfig.selectedModel
            )
            testSucceeded = true
            testStatusMessage = "\(status). Ready to scan documents!"
        } catch {
            testSucceeded = false
            testStatusMessage = error.localizedDescription
        }
    }

    private func refreshModels() async {
        saveDraftKeyIfChanged()
        isRefreshingModels = true
        defer { isRefreshingModels = false }

        do {
            let models = try await geminiService.fetchAvailableModels(apiKey: effectiveKey)
            geminiConfig.availableModels = models
            if !models.contains(geminiConfig.selectedModel), let first = models.first {
                geminiConfig.selectedModel = first
            }
            testSucceeded = true
            testStatusMessage = "Loaded \(models.count) Gemini models from your account."
        } catch {
            testSucceeded = false
            testStatusMessage = error.localizedDescription
        }
    }
}
