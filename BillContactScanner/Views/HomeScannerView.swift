import PhotosUI
import SwiftUI
import UIKit

struct HomeScannerView: View {
    @EnvironmentObject private var permissionManager: PermissionManager
    @EnvironmentObject private var historyStore: ScanHistoryStore
    @EnvironmentObject private var geminiConfig: GeminiConfigStore

    @State private var showQuickCamera = false
    @State private var showDocumentScanner = false
    @State private var showPermissionSheet = false
    @State private var showGeminiSetup = false
    @State private var showContactsBrowser = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    @State private var isProcessingOCR = false
    @State private var activeScanResult: ScannedDocumentResult?
    @State private var alertMessage: String?

    private let textExtractor = DocumentTextExtractor()
    private let parser = SmartContactParser()
    private let geminiService = GeminiContactService()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    permissionStatusBanner
                    geminiSetupBanner
                    scanActionCards
                    quickToolsRow
                    recentHistorySection
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("CardTap")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            showGeminiSetup = true
                        } label: {
                            Image(systemName: geminiConfig.isConfiguredAndReady ? "sparkles" : "sparkle")
                                .foregroundColor(geminiConfig.isConfiguredAndReady ? .indigo : .orange)
                        }
                        .accessibilityLabel("Google Gemini AI Setup")

                        Button {
                            showContactsBrowser = true
                        } label: {
                            Label("Contacts", systemImage: "person.2.fill")
                        }
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showPermissionSheet = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                }
            }
            .fullScreenCover(isPresented: $showQuickCamera) {
                CameraQuickCaptureView { image in
                    Task { await processImages([image]) }
                }
            }
            .fullScreenCover(isPresented: $showDocumentScanner) {
                DocumentCameraRepresentable(
                    onScanComplete: { images in
                        showDocumentScanner = false
                        Task { await processImages(images) }
                    },
                    onCancel: {
                        showDocumentScanner = false
                    },
                    onError: { error in
                        showDocumentScanner = false
                        alertMessage = error.localizedDescription
                    }
                )
                .ignoresSafeArea()
            }
            .sheet(item: $activeScanResult) { result in
                SuggestionReviewSheet(result: result) { record in
                    historyStore.add(record)
                }
            }
            .sheet(isPresented: $showPermissionSheet) {
                PermissionSetupView()
            }
            .sheet(isPresented: $showGeminiSetup) {
                GeminiSetupView()
            }
            .sheet(isPresented: $showContactsBrowser) {
                ContactsBrowserView()
            }
            .onChange(of: selectedPhotoItem) { newItem in
                guard let newItem else { return }
                Task {
                    defer { selectedPhotoItem = nil }
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        await processImages([image])
                    } else {
                        alertMessage = "Could not load the selected photo."
                    }
                }
            }
            .overlay {
                if isProcessingOCR {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                                .scaleEffect(1.2)
                            Text(geminiConfig.isConfiguredAndReady
                                 ? "Gemini AI is finding all contacts, numbers, emails & relative addresses..."
                                 : "Finding Person Name, Company, Numbers, Email & Address...")
                                .font(.subheadline.weight(.medium))
                                .multilineTextAlignment(.center)
                        }
                        .padding(22)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            }
            .alert("Scan Notice", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
            .onAppear {
                permissionManager.refreshStatuses()
            }
        }
    }

    // MARK: - Subviews

    private var permissionStatusBanner: some View {
        Button {
            if !permissionManager.cameraState.isUsable || !permissionManager.contactsState.isUsable {
                Task { await permissionManager.requestAllPermissions() }
            } else {
                showPermissionSheet = true
            }
        } label: {
            HStack(spacing: 12) {
                statusPill(
                    title: "Camera",
                    icon: "camera.fill",
                    isReady: permissionManager.cameraState.isUsable
                )
                statusPill(
                    title: "Contacts R/W",
                    icon: "person.crop.circle.fill",
                    isReady: permissionManager.contactsState.isUsable
                )
                Spacer()
                Text(allPermissionsReady ? "Ready" : "Enable")
                    .font(.caption.weight(.bold))
                    .foregroundColor(allPermissionsReady ? .green : .orange)
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private var geminiSetupBanner: some View {
        Button {
            showGeminiSetup = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(
                        LinearGradient(
                            colors: geminiConfig.isConfiguredAndReady ? [.indigo, .purple] : [.orange, .pink],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 10)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(geminiConfig.isConfiguredAndReady ? "Google Gemini AI Connected" : "Attach Google Gemini AI")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                    Text(geminiConfig.isConfiguredAndReady
                         ? "Model: \(geminiConfig.selectedModel) • Auto-finds all contacts & filters non-contact numbers"
                         : "Step-by-step setup to auto-find person names, companies & relative addresses")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Text(geminiConfig.isConfiguredAndReady ? "Active" : "Setup")
                    .font(.caption.weight(.bold))
                    .foregroundColor(geminiConfig.isConfiguredAndReady ? .green : .indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background((geminiConfig.isConfiguredAndReady ? Color.green : Color.indigo).opacity(0.12), in: Capsule())
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func statusPill(title: String, icon: String, isReady: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundColor(isReady ? .green : .orange)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(.primary)
            Image(systemName: isReady ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.caption2)
                .foregroundColor(isReady ? .green : .orange)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background((isReady ? Color.green : Color.orange).opacity(0.12), in: Capsule())
    }

    private var scanActionCards: some View {
        VStack(spacing: 12) {
            Button {
                Task { await startQuickCamera() }
            } label: {
                HStack(spacing: 16) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 58, height: 58)
                        .background(Color.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Fast Camera Scan")
                            .font(.title3.weight(.bold))
                            .foregroundColor(.white)
                        Text("Scan any document or business card & auto-select")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.9))
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.headline)
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(18)
                .background(
                    LinearGradient(
                        colors: [.blue, .indigo],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 18)
                )
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                Button {
                    Task { await startDocumentScanner() }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "doc.viewfinder.fill")
                            .font(.title2)
                            .foregroundColor(.teal)
                        Text("Auto-Crop Doc")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                        Text("Clear edge scan")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)

                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.title2)
                            .foregroundColor(.purple)
                        Text("From Photos")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                        Text("Saved images")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var quickToolsRow: some View {
        HStack(spacing: 12) {
            Button {
                activeScanResult = ScannedDocumentResult(
                    rawText: "",
                    lines: [],
                    suggestions: [],
                    initialDraft: ContactDraft()
                )
            } label: {
                Label("New Contact", systemImage: "person.badge.plus")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)

            Button {
                showContactsBrowser = true
            } label: {
                Label("Search Contacts", systemImage: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
    }

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recently Saved")
                    .font(.headline)
                Spacer()
                if !historyStore.records.isEmpty {
                    Button("Clear") {
                        historyStore.clear()
                    }
                    .font(.caption)
                }
            }

            if historyStore.records.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.viewfinder")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("Scan any document or business card to auto-select Party Name, Contact Number, Email Address, and Address.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            } else {
                VStack(spacing: 8) {
                    ForEach(historyStore.records) { record in
                        let title = !record.partyName.isEmpty ? record.partyName : (record.contactName.isEmpty ? record.primaryPhone : record.contactName)
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.title2)
                                .foregroundColor(.blue)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(title)
                                    .font(.subheadline.weight(.semibold))
                                if !record.contactName.isEmpty && record.contactName != title {
                                    Text(record.contactName)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                HStack(spacing: 8) {
                                    if !record.primaryPhone.isEmpty {
                                        Text(record.primaryPhone)
                                            .font(.caption)
                                            .foregroundColor(.green)
                                    }
                                    if !record.primaryEmail.isEmpty {
                                        Text(record.primaryEmail)
                                            .font(.caption)
                                            .foregroundColor(.purple)
                                    }
                                }
                                if !record.address.isEmpty {
                                    Text(record.address)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer()

                            if WhatsAppService.normalizedWhatsAppDigits(from: record.primaryPhone) != nil {
                                Button {
                                    _ = WhatsAppService.openChat(phone: record.primaryPhone)
                                } label: {
                                    Image(systemName: "message.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.white)
                                        .padding(8)
                                        .background(Color.green, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Send WhatsApp Message")
                            }

                            Text(record.actionTaken)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.green.opacity(0.12), in: Capsule())
                                .foregroundColor(.green)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }

    private var allPermissionsReady: Bool {
        permissionManager.cameraState.isUsable && permissionManager.contactsState.isUsable
    }

    // MARK: - Actions

    private func startQuickCamera() async {
        let granted = await permissionManager.requestCameraPermission()
        if granted {
            showQuickCamera = true
        } else {
            showPermissionSheet = true
        }
    }

    private func startDocumentScanner() async {
        guard DocumentCameraRepresentable.isSupported else {
            alertMessage = "Document camera scanning is not supported on this device. Use Fast Camera Scan or Photos instead."
            return
        }
        let granted = await permissionManager.requestCameraPermission()
        if granted {
            showDocumentScanner = true
        } else {
            showPermissionSheet = true
        }
    }

    private func processImages(_ images: [UIImage]) async {
        isProcessingOCR = true
        defer { isProcessingOCR = false }

        do {
            let recognizedLines: [RecognizedTextLine]
            do {
                recognizedLines = try await textExtractor.extractTextLines(from: images)
            } catch DocumentTextExtractorError.noTextDetected
                where geminiConfig.isConfiguredAndReady && geminiConfig.sendImageToGemini {
                recognizedLines = []
            }

            if geminiConfig.isConfiguredAndReady {
                do {
                    let aiResult = try await geminiService.extractContacts(
                        images: images,
                        recognizedLines: recognizedLines,
                        apiKey: geminiConfig.trimmedAPIKey,
                        model: geminiConfig.selectedModel,
                        sendImages: geminiConfig.sendImageToGemini
                    )
                    activeScanResult = aiResult
                    return
                } catch {
                    if recognizedLines.isEmpty {
                        alertMessage = error.localizedDescription
                        return
                    }
                    let offline = parser.parse(recognizedLines: recognizedLines)
                    activeScanResult = ScannedDocumentResult(
                        rawText: offline.rawText,
                        lines: offline.lines,
                        suggestions: offline.suggestions,
                        initialDraft: offline.initialDraft,
                        detectedContacts: offline.detectedContacts,
                        ignoredNumbers: offline.ignoredNumbers,
                        extractionEngine: .offlineParser(fallbackReason: error.localizedDescription),
                        documentSummary: offline.documentSummary
                    )
                    return
                }
            }

            let parsed = parser.parse(recognizedLines: recognizedLines)
            activeScanResult = parsed
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}
