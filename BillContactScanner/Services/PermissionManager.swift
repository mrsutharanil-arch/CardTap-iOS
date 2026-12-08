import AVFoundation
import Contacts
import Foundation
import UIKit

enum PermissionState: Equatable {
    case notDetermined
    case granted
    case limited
    case denied

    var isUsable: Bool {
        self == .granted || self == .limited
    }

    var badgeText: String {
        switch self {
        case .notDetermined: return "Not Set"
        case .granted: return "Allowed"
        case .limited: return "Limited"
        case .denied: return "Blocked"
        }
    }
}

@MainActor
final class PermissionManager: ObservableObject {
    @Published private(set) var cameraState: PermissionState = .notDetermined
    @Published private(set) var contactsState: PermissionState = .notDetermined

    private let contactStore = CNContactStore()

    init() {
        refreshStatuses()
    }

    func refreshStatuses() {
        cameraState = mapCameraStatus(AVCaptureDevice.authorizationStatus(for: .video))
        contactsState = mapContactsStatus(CNContactStore.authorizationStatus(for: .contacts))
    }

    func requestCameraPermission() async -> Bool {
        let current = AVCaptureDevice.authorizationStatus(for: .video)
        switch current {
        case .authorized:
            cameraState = .granted
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            cameraState = granted ? .granted : .denied
            return granted
        case .denied, .restricted:
            cameraState = .denied
            return false
        @unknown default:
            cameraState = .denied
            return false
        }
    }

    func requestContactsPermission() async -> Bool {
        let current = CNContactStore.authorizationStatus(for: .contacts)
        if current == .authorized {
            contactsState = .granted
            return true
        }
        if #available(iOS 18.0, *), current.rawValue == 4 {
            contactsState = .limited
            return true
        }
        if current == .denied || current == .restricted {
            contactsState = .denied
            return false
        }

        do {
            let granted = try await contactStore.requestAccess(for: .contacts)
            refreshStatuses()
            return granted || contactsState.isUsable
        } catch {
            refreshStatuses()
            return false
        }
    }

    func requestAllPermissions() async {
        _ = await requestCameraPermission()
        _ = await requestContactsPermission()
    }

    func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func mapCameraStatus(_ status: AVAuthorizationStatus) -> PermissionState {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }

    private func mapContactsStatus(_ status: CNAuthorizationStatus) -> PermissionState {
        if #available(iOS 18.0, *), status.rawValue == 4 {
            return .limited
        }
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        case .limited: return .limited
        @unknown default: return .denied
        }
    }
}
