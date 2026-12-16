import Foundation
import ServiceManagement

/// Manages macOS Login Item registration via SMAppService.mainApp.
@MainActor
enum LaunchAtLoginManager {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var statusDescription: String? {
        switch SMAppService.mainApp.status {
        case .requiresApproval:
            return "Sistem Ayarları > Oturum Açma Öğeleri'nden onaylayın"
        default:
            return nil
        }
    }

    static func setEnabled(_ enabled: Bool) -> (success: Bool, message: String) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    return (true, "Sistem Ayarları > Oturum Açma Öğeleri'nden onay bekleniyor")
                }
                return (true, "Oturum açılışında başlatma etkinleştirildi")
            } else {
                try SMAppService.mainApp.unregister()
                return (true, "Oturum açılışında başlatma kapatıldı")
            }
        } catch {
            return (false, "Ayarlanamadı: \(error.localizedDescription)")
        }
    }
}
