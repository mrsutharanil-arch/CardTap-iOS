import Foundation
import Security

@MainActor
final class GeminiConfigStore: ObservableObject {
    @Published var apiKey: String {
        didSet {
            saveKeychainValue(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
        }
    }

    @Published var selectedModel: String {
        didSet {
            UserDefaults.standard.set(selectedModel, forKey: Self.modelKey)
        }
    }

    @Published var sendImageToGemini: Bool {
        didSet {
            UserDefaults.standard.set(sendImageToGemini, forKey: Self.sendImageKey)
        }
    }

    @Published var availableModels: [String]

    nonisolated static let defaultModels: [String] = [
        "gemini-2.5-flash",
        "gemini-2.0-flash",
        "gemini-2.5-flash-lite",
        "gemini-2.5-pro"
    ]

    private static let enabledKey = "cardtap_gemini_enabled_v1"
    private static let modelKey = "cardtap_gemini_model_v1"
    private static let sendImageKey = "cardtap_gemini_send_image_v1"
    private static let keychainAccount = "gemini_api_key"
    private static let keychainService = Bundle.main.bundleIdentifier ?? "com.atexh.billcontactscanner"

    init() {
        let savedKey = Self.loadKeychainValue() ?? ""
        self.apiKey = savedKey

        if UserDefaults.standard.object(forKey: Self.enabledKey) != nil {
            self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        } else {
            self.isEnabled = !savedKey.isEmpty
        }

        let storedModel = UserDefaults.standard.string(forKey: Self.modelKey) ?? "gemini-2.5-flash"
        self.selectedModel = storedModel.isEmpty ? "gemini-2.5-flash" : storedModel

        if UserDefaults.standard.object(forKey: Self.sendImageKey) != nil {
            self.sendImageToGemini = UserDefaults.standard.bool(forKey: Self.sendImageKey)
        } else {
            self.sendImageToGemini = true
        }

        self.availableModels = Self.defaultModels
    }

    var trimmedAPIKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasAPIKey: Bool {
        !trimmedAPIKey.isEmpty
    }

    var isConfiguredAndReady: Bool {
        isEnabled && hasAPIKey
    }

    var maskedKeyPreview: String {
        let key = trimmedAPIKey
        guard key.count > 8 else { return key.isEmpty ? "Not set" : "••••" }
        let prefix = key.prefix(4)
        let suffix = key.suffix(4)
        return "\(prefix)••••••••\(suffix)"
    }

    func attachAPIKey(_ rawKey: String) {
        let cleaned = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        apiKey = cleaned
        if !cleaned.isEmpty {
            isEnabled = true
        }
    }

    func clearAPIKey() {
        apiKey = ""
        isEnabled = false
    }

    // MARK: - Keychain Persistence

    private func saveKeychainValue(_ value: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount
        ]
        SecItemDelete(query as CFDictionary)

        guard !value.isEmpty, let data = value.data(using: .utf8) else {
            return
        }

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func loadKeychainValue() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        return string
    }
}
