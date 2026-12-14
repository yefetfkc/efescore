import SwiftUI
import ServiceManagement

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark, black
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "Sistem"
        case .light: return "Açık"
        case .dark: return "Koyu"
        case .black: return "Siyah"
        }
    }
}

/// Tüm ayarlar burada; UserDefaults'ta saklanır, değişince `Prefs.didChange` bildirimi yayılır.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    static let didChange = Notification.Name("efeScorePrefsChanged")

    private let d = UserDefaults.standard
    /// Sayfadan gelen "state" iletisi işlenirken true: değişiklik sayfaya geri yollanmaz.
    private(set) var syncingFromPage = false

    @Published var showDock: Bool { didSet { put("showDock", showDock) } }
    @Published var showOnLaunch: Bool { didSet { put("showOnLaunch", showOnLaunch) } }
    @Published var alwaysOnTop: Bool { didSet { put("alwaysOnTop", alwaysOnTop) } }
    @Published var closeHides: Bool { didSet { put("closeHides", closeHides) } }
    @Published var theme: AppTheme { didSet { put("theme", theme.rawValue) } }
    @Published var zoomPercent: Double { didSet { put("zoomPercent", zoomPercent) } }
    @Published var menuLive: Bool { didSet { put("menuLive", menuLive) } }
    @Published var notifyMac: Bool {
        didSet { put("notifyMac", notifyMac); if notifyMac { Notifier.shared.requestIfNeeded() } }
    }
    @Published var goalSound: Bool { didSet { put("goalSound", goalSound) } }
    @Published var notifySound: Bool { didSet { put("notifySound", notifySound) } }

    private init() {
        func b(_ k: String, _ def: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? def }
        // Eski sürümde "hideDockIcon" vardı (varsayılan: gizli).
        showDock = UserDefaults.standard.object(forKey: "showDock") as? Bool
            ?? !(UserDefaults.standard.object(forKey: "hideDockIcon") as? Bool ?? true)
        showOnLaunch = b("showOnLaunch", true)
        alwaysOnTop = b("alwaysOnTop", false)
        closeHides = b("closeHides", true)
        theme = AppTheme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system
        let z = UserDefaults.standard.object(forKey: "zoomPercent") as? Double ?? 100
        zoomPercent = min(130, max(85, z))
        menuLive = b("menuLive", true)
        notifyMac = b("notifyMac", true)
        goalSound = b("goalSound", true)
        notifySound = b("notifySound", true)
    }

    private func put(_ key: String, _ value: Any) {
        d.set(value, forKey: key)
        NotificationCenter.default.post(name: Self.didChange, object: nil, userInfo: ["key": key])
    }

    func fromPage(_ body: (Prefs) -> Void) {
        syncingFromPage = true
        body(self)
        syncingFromPage = false
    }
}

/// Girişte başlat (SMAppService.mainApp).
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var enabled: Bool { status == .enabled }
    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
