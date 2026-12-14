import AppKit
import UserNotifications

/// Sayfadan gelen "notify" iletilerini yerli macOS bildirimine çevirir.
/// Bildirime tıklanınca onOpen(url) çağrılır.
///
/// İzin isteği açılışta değil, pencere öne gelip uygulama etkin olunca (ya da kullanıcı ayarı açınca)
/// yapılır: Dock'suz (accessory) uygulama arka plandayken istenen izin penceresi görünmeden düşebiliyordu.
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    var onOpen: ((String) -> Void)?
    @Published private(set) var status: UNAuthorizationStatus = .notDetermined
    private var asked = false

    var allowed: Bool { status == .authorized || status == .provisional }
    var statusText: String {
        switch status {
        case .authorized, .provisional, .ephemeral: return "İzin verildi"
        case .denied: return "İzin verilmedi"
        default: return "Henüz sorulmadı"
        }
    }

    func setup() {
        UNUserNotificationCenter.current().delegate = self
        refresh()
    }

    func refresh() {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            DispatchQueue.main.async { self.status = s.authorizationStatus }
        }
    }

    /// Durum "sorulmadı" ise, uygulamayı öne alıp izin penceresini ister (oturum başına bir kez).
    func requestIfNeeded() {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            DispatchQueue.main.async {
                self.status = s.authorizationStatus
                guard s.authorizationStatus == .notDetermined, !self.asked else { return }
                self.asked = true
                NSApp.activate(ignoringOtherApps: true)
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, err in
                    efeLog("bildirim izni: \(ok)\(err.map { " hata=\($0.localizedDescription)" } ?? "")")
                    self.refresh()
                }
            }
        }
    }

    func openSystemSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(u)
        }
    }

    func post(title: String, body: String, url: String) {
        guard Prefs.shared.notifyMac else { efeLog("bildirim atlandı: Mac bildirimleri kapalı"); return }
        guard allowed else { efeLog("bildirim atlandı: izin yok (\(statusText))"); return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if Prefs.shared.notifySound { content.sound = .default }
        content.userInfo = ["url": url]
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { err in
            efeLog("bildirim gönderildi: \(title)\(err.map { " hata=\($0.localizedDescription)" } ?? "")")
        }
    }

    // Uygulama öndeyken de bildirim göster.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(Prefs.shared.notifySound ? [.banner, .list, .sound] : [.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let url = response.notification.request.content.userInfo["url"] as? String ?? ""
        DispatchQueue.main.async { self.onOpen?(url) }
        completionHandler()
    }
}
