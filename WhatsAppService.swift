import Foundation
import UIKit

enum WhatsAppService {
    /// Normalizes a phone number into digits with country code (defaults to India `91` for 10-digit numbers).
    static func normalizedWhatsAppDigits(from rawPhone: String, defaultCountryCode: String = "91") -> String? {
        let trimmed = rawPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        let digitsOnly = trimmed.filter(\.isNumber)
        guard digitsOnly.count >= 10 else { return nil }

        if trimmed.hasPrefix("+") {
            return digitsOnly
        }
        if digitsOnly.count == 10 {
            return defaultCountryCode + digitsOnly
        }
        if digitsOnly.count == 11 && digitsOnly.hasPrefix("0") {
            return defaultCountryCode + String(digitsOnly.dropFirst())
        }
        return digitsOnly
    }

    @MainActor
    static func openChat(phone: String, message: String = "") -> Bool {
        guard let targetDigits = normalizedWhatsAppDigits(from: phone) else {
            return false
        }

        let encodedMessage = message.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let queryText = encodedMessage.isEmpty ? "" : "&text=\(encodedMessage)"

        if let appCheck = URL(string: "whatsapp://"),
           UIApplication.shared.canOpenURL(appCheck),
           let appURL = URL(string: "whatsapp://send?phone=\(targetDigits)\(queryText)") {
            UIApplication.shared.open(appURL)
            return true
        }

        let webText = encodedMessage.isEmpty ? "" : "?text=\(encodedMessage)"
        if let webURL = URL(string: "https://wa.me/\(targetDigits)\(webText)") {
            UIApplication.shared.open(webURL)
            return true
        }

        return false
    }
}
