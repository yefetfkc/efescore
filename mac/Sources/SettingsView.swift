import SwiftUI
import AppKit

// MARK: - Kısayol kaydedici

/// Tıklayınca "tuş birleşimine bas" bekler; geçerliyse kaydı dener, olmazsa uyarıp eskisine döner.
final class RecorderButton: NSButton {
    private var recording = false
    private var monitor: Any?
    var display = "" { didSet { if !recording { title = display } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        bezelStyle = .rounded
        target = self
        action = #selector(toggle)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func toggle() { recording ? stop() : start() }

    private func start() {
        recording = true
        title = "Tuş birleşimine bas… (Esc: vazgeç)"
        HotKey.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            self?.handle(e)
            return nil
        }
        NotificationCenter.default.addObserver(self, selector: #selector(stop), name: NSWindow.didResignKeyNotification, object: window)
    }

    @objc private func stop() {
        guard recording else { return }
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        NotificationCenter.default.removeObserver(self)
        HotKey.shared.resume()
        title = display
    }

    private func keyLabel(_ e: NSEvent) -> String {
        let names: [Int: String] = [49: "Boşluk", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                    122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
                                    100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let n = names[Int(e.keyCode)] { return n }
        return e.charactersIgnoringModifiers?.uppercased() ?? "?"
    }

    private func handle(_ e: NSEvent) {
        if e.keyCode == 53 { stop(); return }   // Esc
        let mods = HotKey.carbonMods(e.modifierFlags)
        let code = UInt32(e.keyCode)
        if let why = HotKey.validate(code: code, mods: mods) {
            stop()
            DispatchQueue.main.async { Self.alert("Bu kısayol kullanılamaz", why) }
            return
        }
        stop()   // eskisini geri kaydeder; change() önce siler, sonra yenisini dener
        let st = HotKey.shared.change(code: code, mods: mods, label: keyLabel(e))
        if st != noErr {
            DispatchQueue.main.async {
                Self.alert("Kısayol kaydedilemedi",
                           "\(HotKey.format(mods: mods, label: self.keyLabel(e))) başka bir uygulama ya da sistem tarafından kullanılıyor olabilir (hata \(st)). Eski kısayola (\(HotKey.shared.display)) dönüldü.")
            }
        }
    }

    static func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "Tamam")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    let display: String
    func makeNSView(context: Context) -> RecorderButton {
        let b = RecorderButton(frame: .zero)
        b.display = display
        b.title = display
        return b
    }
    func updateNSView(_ b: RecorderButton, context: Context) { b.display = display }
}

// MARK: - Ayarlar penceresi

final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()
    @Published var tab = 0
}

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private convenience init() {
        let host = NSHostingController(rootView: SettingsView())
        let w = NSWindow(contentViewController: host)
        w.title = "Ayarlar"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 520, height: 460))
        w.center()
        self.init(window: w)
    }

    func open(tab: Int? = nil) {
        if let tab { SettingsModel.shared.tab = tab }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var model = SettingsModel.shared
    var body: some View {
        TabView(selection: $model.tab) {
            GeneralTab().tabItem { Label("Genel", systemImage: "gearshape") }.tag(0)
            AppearanceTab().tabItem { Label("Görünüm", systemImage: "paintbrush") }.tag(1)
            NotificationsTab().tabItem { Label("Bildirimler", systemImage: "bell") }.tag(2)
            AccountTab().tabItem { Label("Hesap", systemImage: "person.crop.circle") }.tag(3)
        }
        .frame(width: 520, height: 460)
    }
}

private final class LoginModel: ObservableObject {
    @Published var on = LoginItem.enabled
    @Published var note = ""
}

private struct GeneralTab: View {
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var hk = HotKey.shared
    @StateObject private var login = LoginModel()

    var body: some View {
        Form {
            Section("Kısayol") {
                LabeledContent("Gizle / göster") {
                    HStack {
                        ShortcutRecorder(display: hk.display).frame(width: 210)
                        Button("Varsayılana dön") {
                            let st = hk.resetToDefault()
                            if st != noErr { RecorderButton.alert("Kısayol kaydedilemedi", "Varsayılan kısayol kaydedilemedi (hata \(st)).") }
                        }
                    }
                }
            }
            Section("Açılış") {
                Toggle("Girişte başlat", isOn: Binding(get: { login.on }, set: { setLogin($0) }))
                if !login.note.isEmpty { Text(login.note).font(.caption).foregroundStyle(.secondary) }
                Picker("Açılışta", selection: $prefs.showOnLaunch) {
                    Text("Pencereyi göster").tag(true)
                    Text("Gizli başlat").tag(false)
                }
            }
            Section("Pencere") {
                Toggle("Dock'ta göster", isOn: $prefs.showDock)
                Toggle("Her zaman üstte", isOn: $prefs.alwaysOnTop)
                Picker("Pencere kapatılınca", selection: $prefs.closeHides) {
                    Text("Gizle").tag(true)
                    Text("Uygulamadan çık").tag(false)
                }
                Text("Gizlenince uygulama menü çubuğunda çalışmaya devam eder.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func setLogin(_ on: Bool) {
        do {
            try LoginItem.set(on)
            login.note = LoginItem.status == .requiresApproval ? "Sistem Ayarları > Genel > Giriş Öğeleri'nde onay vermen gerekiyor." : ""
        } catch {
            login.note = "Değiştirilemedi: \(error.localizedDescription)"
        }
        login.on = LoginItem.enabled
    }
}

private struct AppearanceTab: View {
    @ObservedObject var prefs = Prefs.shared
    var body: some View {
        Form {
            Section("Tema") {
                Picker("Tema", selection: $prefs.theme) {
                    ForEach(AppTheme.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Tema sayfaya iletilir; sayfada değiştirirsen burada da güncellenir.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Sayfa") {
                LabeledContent("Yakınlaştırma") {
                    HStack {
                        Slider(value: $prefs.zoomPercent, in: 85...130, step: 5).frame(width: 190)
                        Text("%\(Int(prefs.zoomPercent))").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Button("%100'e dön") { prefs.zoomPercent = 100 }.disabled(prefs.zoomPercent == 100)
            }
            Section("Menü çubuğu") {
                Toggle("Canlı skoru göster", isOn: $prefs.menuLive)
                Text("Açıkken simgenin yanında favori canlı maçın kısa skoru görünür (ör. GS 1-0).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct NotificationsTab: View {
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var notifier = Notifier.shared
    var body: some View {
        Form {
            Section("Mac bildirimleri") {
                Toggle("Mac bildirimleri", isOn: $prefs.notifyMac)
                LabeledContent("İzin durumu") {
                    Text(notifier.statusText).foregroundStyle(notifier.allowed ? Color.secondary : Color.orange)
                }
                if notifier.status == .denied {
                    Button("Sistem Ayarları'nı aç") { notifier.openSystemSettings() }
                } else if notifier.status == .notDetermined {
                    Button("İzin iste") { notifier.requestIfNeeded() }
                }
            }
            Section("Ses") {
                Toggle("Gol sesi", isOn: $prefs.goalSound)
                Toggle("Bildirim sesi çal", isOn: $prefs.notifySound)
            }
        }
        .formStyle(.grouped)
        .onAppear { notifier.refresh() }
    }
}

private final class NoteModel: ObservableObject { @Published var text = "" }

private struct AccountTab: View {
    @StateObject private var note = NoteModel()
    var body: some View {
        Form {
            Section("Sunucu") {
                LabeledContent("Adres") { Text(Config.serverURL.absoluteString).textSelection(.enabled) }
            }
            Section("Oturum ve veri") {
                Button("Oturumu kapat") { AppDelegate.shared?.main.signOut { note.text = "Oturum kapatıldı, sayfa yeniden yükleniyor." } }
                Button("Önbelleği temizle") { AppDelegate.shared?.main.clearCache { note.text = "Önbellek temizlendi." } }
                if !note.text.isEmpty { Text(note.text).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}
