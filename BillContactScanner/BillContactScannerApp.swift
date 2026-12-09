import SwiftUI

@main
struct BillContactScannerApp: App {
    @StateObject private var permissionManager = PermissionManager()
    @StateObject private var historyStore = ScanHistoryStore()
    @StateObject private var geminiConfig = GeminiConfigStore()

    var body: some Scene {
        WindowGroup {
            HomeScannerView()
                .environmentObject(permissionManager)
                .environmentObject(historyStore)
                .environmentObject(geminiConfig)
        }
    }
}
