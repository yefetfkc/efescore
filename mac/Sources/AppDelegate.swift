import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static weak var shared: AppDelegate?
    private(set) var main: MainWindowController!
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private let popover = NSPopover()
    private var dockItems: [NSMenuItem] = []
    private var liveSink: AnyCancellable?

    // MARK: Yaşam döngüsü

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        // Aynı anda tek kopya: ikinci açılışta öndekini getir.
        let me = NSRunningApplication.current
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first(where: { $0.processIdentifier != me.processIdentifier }) {
            other.activate()
            NSApp.terminate(nil)
            return
        }

        NSApp.mainMenu = buildMainMenu()
        main = MainWindowController()
        Notifier.shared.setup()
        Notifier.shared.onOpen = { [weak self] url in self?.openMatch(url) }
        installStatusItem()
        buildStatusMenu()
        buildPopover()
        NotificationCenter.default.addObserver(forName: Prefs.didChange, object: nil, queue: .main) { [weak self] n in
            self?.prefChanged(n.userInfo?["key"] as? String ?? "")
        }
        liveSink = LiveStore.shared.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateStatusTitle() }

        main.loadHome()
        if Prefs.shared.showOnLaunch { main.bringToFront() }

        HotKey.shared.action = { [weak self] in self?.toggleMainWindow() }
        let ok = HotKey.shared.register()
        efeLog("genel kısayol \(HotKey.shared.display): RegisterEventHotKey dönüşü=\(HotKey.shared.lastStatus) kayıtlı=\(ok)")
        #if EFE_DEBUG
        startDebugPolling()
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            let f = self?.statusItem?.button?.window?.frame
            efeLog("menü çubuğu simgesi: görünür=\(self?.statusItem?.isVisible ?? false) çerçeve=\(f.map { "\($0)" } ?? "yok")")
        }
        efeLog("sunucu=\(Config.serverURL.host ?? "?") dockGizli=\(!Prefs.shared.showDock)")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { main.bringToFront() }
        return true
    }

    /// efescore://mac/<lig>:<id> (Raycast eklentisi): pencereyi öne getirip maçı aç.
    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls {
            guard let hash = MatchFeed.hash(fromSchemeURL: u) else { efeLog("efescore adresi reddedildi"); continue }
            efeLog("efescore adresi: \(hash)")
            openMatch(hash)
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        if let s = statusItem { NSStatusBar.system.removeStatusItem(s) }
    }

    // MARK: Göster / gizle (⌘E ve menü çubuğu simgesi)

    /// Pencere öndeyse gizle (önceki uygulamaya dön), değilse öne getir.
    @objc func toggleMainWindow() {
        if NSApp.isActive, let w = main.window, w.isVisible, !w.isMiniaturized, w.isKeyWindow || w.isMainWindow {
            NSApp.hide(nil)
        } else {
            NSApp.unhide(nil)
            main.bringToFront()
        }
    }

    @objc private func showMain() { NSApp.unhide(nil); main.bringToFront() }
    @objc private func reload() { main.reload() }
    @objc private func goBack() { main.goBack() }
    @objc private func goForward() { main.goForward() }
    @objc private func about() { NSApp.orderFrontStandardAboutPanel(nil) }
    @objc func openSettings() { popover.performClose(nil); SettingsWindowController.shared.open() }

    /// Menü çubuğu penceresinden: pencere gözle görünüyorsa gizle, değilse göster (uygulama etkin olmasa da).
    private func toggleFromPopover() {
        if let w = main.window, w.isVisible, w.occlusionState.contains(.visible) { NSApp.hide(nil) } else { showMain() }
    }

    func openMatch(_ url: String) {
        popover.performClose(nil)
        NSApp.unhide(nil)
        main.bringToFront()
        main.applyHash(from: url)
    }

    // MARK: Dock simgesi ve ayar değişiklikleri

    @objc private func toggleDock(_ sender: NSMenuItem) { Prefs.shared.showDock.toggle() }

    private func prefChanged(_ key: String) {
        switch key {
        case "showDock":
            let show = Prefs.shared.showDock
            NSApp.setActivationPolicy(show ? .regular : .accessory)
            for i in dockItems { i.state = show ? .on : .off }
            // Politika değişince uygulama arka plana düşebilir: açık pencereleri önde tut.
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                for w in NSApp.windows where w.isVisible && !(w is NSPanel) && w.canBecomeKey { w.orderFrontRegardless() }
            }
        case "menuLive": updateStatusTitle()
        default: break
        }
    }

    private func dockMenuItem() -> NSMenuItem {
        let i = NSMenuItem(title: "Dock'ta Göster", action: #selector(toggleDock(_:)), keyEquivalent: "")
        i.target = self
        i.state = Prefs.shared.showDock ? .on : .off
        dockItems.append(i)
        return i
    }

    // MARK: Menü çubuğu simgesi

    private func installStatusItem() {
        let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let img = NSImage(named: "MenuBarIcon") {
            img.isTemplate = true
            img.size = NSSize(width: 18, height: 18)
            s.button?.image = img
        } else {
            s.button?.image = NSImage(systemSymbolName: "sportscourt", accessibilityDescription: "efeScore")
        }
        s.button?.toolTip = "efeScore"
        s.button?.target = self
        s.button?.action = #selector(statusClicked)
        s.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = s
    }

    private func buildStatusMenu() {
        let toggle = NSMenuItem(title: "Göster / Gizle", action: #selector(toggleMainWindow), keyEquivalent: "")
        toggle.target = self
        let settings = NSMenuItem(title: "Ayarlar…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        let quit = NSMenuItem(title: "Çıkış", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        for i in [toggle, settings, .separator(), quit] { statusMenu.addItem(i) }
    }

    private func buildPopover() {
        let actions = PopoverActions(
            openMatch: { [weak self] in self?.openMatch($0) },
            toggleWindow: { [weak self] in self?.popover.performClose(nil); self?.toggleFromPopover() },
            reload: { [weak self] in self?.popover.performClose(nil); self?.main.reload() },
            openSettings: { [weak self] in self?.openSettings() },
            quit: { NSApp.terminate(nil) })
        let host = NSHostingController(rootView: PopoverView(actions: actions))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
    }

    func showPopover() {
        guard let b = statusItem?.button else { return }
        if popover.isShown { popover.performClose(nil) } else { popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY) }
    }

    /// Menü çubuğu simgesinin yanındaki canlı skor yazısı.
    private func updateStatusTitle() {
        guard let b = statusItem?.button else { return }
        if Prefs.shared.menuLive, let h = LiveStore.shared.headline {
            let text = " " + String(h.text.prefix(30))
            if let c = h.color {
                // Renkli yazı: sistem renkleri aydınlık/karanlık menü çubuğuna uyar.
                b.attributedTitle = NSAttributedString(string: text, attributes: [
                    .foregroundColor: c, .font: NSFont.menuBarFont(ofSize: 0)])
            } else {
                b.attributedTitle = NSAttributedString(string: "")
                b.title = text
            }
            b.imagePosition = .imageLeft
        } else {
            b.attributedTitle = NSAttributedString(string: "")
            b.title = ""
            b.imagePosition = .imageOnly
        }
    }

    /// Sol tık: popover. Sağ tık (ya da ⌃ tık): kısa menü.
    @objc private func statusClicked() {
        guard let e = NSApp.currentEvent else { showPopover(); return }
        if e.type == .rightMouseUp || e.modifierFlags.contains(.control) {
            popover.performClose(nil)
            statusItem?.menu = statusMenu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else {
            showPopover()
        }
    }

    // MARK: Ana menü

    private func item(_ title: String, _ action: Selector?, _ key: String = "",
                      _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = target ?? (action.map { responds(to: $0) } == true ? self : nil)
        return i
    }

    private func buildMainMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ m: NSMenu, to bar: NSMenu) {
            let i = NSMenuItem(title: m.title, action: nil, keyEquivalent: "")
            i.submenu = m
            bar.addItem(i)
        }

        let app = NSMenu(title: "efeScore")
        app.addItem(item("efeScore Hakkında", #selector(about)))
        app.addItem(.separator())
        app.addItem(item("Ayarlar…", #selector(openSettings), ","))
        app.addItem(dockMenuItem())
        app.addItem(.separator())
        app.addItem(item("efeScore'u Gizle", #selector(NSApplication.hide(_:)), "h", target: NSApp))
        app.addItem(item("Diğerlerini Gizle", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option], target: NSApp))
        app.addItem(item("Tümünü Göster", #selector(NSApplication.unhideAllApplications(_:)), "", target: NSApp))
        app.addItem(.separator())
        app.addItem(item("efeScore'tan Çık", #selector(NSApplication.terminate(_:)), "q", target: NSApp))
        add(app, to: bar)

        let edit = NSMenu(title: "Düzen")
        edit.addItem(item("Geri Al", Selector(("undo:")), "z"))
        edit.addItem(item("Yinele", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Kes", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Kopyala", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Yapıştır", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Tümünü Seç", #selector(NSText.selectAll(_:)), "a"))
        add(edit, to: bar)

        let view = NSMenu(title: "Görünüm")
        view.addItem(item("Yenile", #selector(reload), "r"))
        // ⌘[ / ⌘] menüde tanımlı değil: tuş sayfaya gider (sayfa kendi geri/ileri'sini yapar).
        view.addItem(item("Geri", #selector(goBack)))
        view.addItem(item("İleri", #selector(goForward)))
        view.addItem(.separator())
        view.addItem(item("Tam Ekran", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        add(view, to: bar)

        let win = NSMenu(title: "Pencere")
        win.addItem(item("Küçült", #selector(NSWindow.performMiniaturize(_:)), "m"))
        win.addItem(item("Pencereyi Kapat", #selector(NSWindow.performClose(_:)), "w"))
        NSApp.windowsMenu = win
        add(win, to: bar)
        return bar
    }
}

#if EFE_DEBUG
// Yalnız hata ayıklama derlemesinde (EFESCORE_DEBUG=1 bash derle.sh): komut dosyasından köprü ve pencere denemesi.
// Komut dosyası yolu EFESCORE_DEBUG_CMD ortam değişkeninden okunur. Sürüm derlemesinde bu kod yoktur.
extension AppDelegate {
    func startDebugPolling() {
        guard let path = ProcessInfo.processInfo.environment["EFESCORE_DEBUG_CMD"] else { return }
        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let text = try? String(contentsOfFile: path, encoding: .utf8), !text.isEmpty else { return }
            try? "".write(toFile: path, atomically: true, encoding: .utf8)
            for line in text.split(separator: "\n") { self?.debugRun(String(line)) }
        }
        efeLog("hata ayıklama komut dosyası izleniyor: \(path)")
    }

    private func debugRun(_ cmd: String) {
        efeLog("hata ayıklama komutu: \(cmd)")
        let parts = cmd.split(separator: " ", maxSplits: 1).map(String.init)
        switch parts[0] {
        case "settings": SettingsWindowController.shared.open(tab: Int(parts.dropFirst().first ?? "0") ?? 0)
        case "popover": showPopover()
        case "popoverclose": popover.performClose(nil)
        case "showmain": showMain()
        case "page":   // sahte sayfa: efeScoreNative.apply tanımlı; köprüyü gerçekten WKWebView içinden dener
            main.debugLoadFakePage()
        case "live":
            main.debugEval("webkit.messageHandlers.efeScore.postMessage({type:'live',items:[{id:1,short:'GS 1-0 FB',detail:\"34'\",url:'#mac=tur.1:123',fav:true},{id:2,short:'BJK 0-0 TS',detail:\"12'\",url:'#mac=tur.1:124',fav:false}]})")
        case "notify":
            main.debugEval("webkit.messageHandlers.efeScore.postMessage({type:'notify',title:'GOL! GS 1-0',body:'Icardi 34. dakika',url:'#mac=tur.1:123'})")
        case "state":
            main.debugEval("webkit.messageHandlers.efeScore.postMessage({type:'state',theme:'\(parts.count > 1 ? parts[1] : "dark")',sound:false})")
        case "sharecard":   // sharecard <lg:id>: maçı açıp kartı kaydettirir (İndirilenler'e yazma denemesi)
            main.debugEval("location.hash='#mac=\(parts.count > 1 ? parts[1] : "")';setTimeout(()=>shareCard(),5000)")
        case "pagedump": main.debugEval("document.body.innerText", log: true)
        case "ids":
            let mine = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            for w in mine where (w[kCGWindowOwnerPID as String] as? Int32) == ProcessInfo.processInfo.processIdentifier {
                efeLog("pencere id=\(w[kCGWindowNumber as String] ?? "?") ad=\(w[kCGWindowName as String] ?? "") katman=\(w[kCGWindowLayer as String] ?? "") sınır=\(w[kCGWindowBounds as String] ?? "")")
            }
        case "title":
            var col = "yok"
            if let at = statusItem?.button?.attributedTitle, at.length > 0, let c = at.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor { col = c.description }
            efeLog("menü çubuğu yazısı='\(statusItem?.button?.title ?? "")' renk=\(col)")
        case "livejson":   // livejson <items json dizisi>
            main.debugEval("webkit.messageHandlers.efeScore.postMessage({type:'live',items:\(parts.count > 1 ? parts[1] : "[]")})")
        case "notifyjson":   // notifyjson <title>|<body>|<url>
            let p = (parts.count > 1 ? parts[1] : "").components(separatedBy: "|")
            if p.count == 3 { main.debugEval("webkit.messageHandlers.efeScore.postMessage({type:'notify',title:'\(p[0])',body:'\(p[1])',url:'\(p[2])'})") }
        case "shot":   // shot <yol>: yalnız kendi menü çubuğu düğmemizi (kendi görünümümüzü) PNG'ye çizer
            if let b = statusItem?.button, let rep = b.bitmapImageRepForCachingDisplay(in: b.bounds), parts.count > 1 {
                b.cacheDisplay(in: b.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
                efeLog("shot yazıldı \(parts[1])")
            }
        case "menulive": Prefs.shared.menuLive = (parts.count > 1 ? parts[1] : "1") == "1"
        case "hk":   // hk <tuşKodu> <carbonDeğiştirici>: kayıt hatası ve geri dönüş denemesi
            let p = (parts.count > 1 ? parts[1] : "").split(separator: " ").compactMap { UInt32($0) }
            if p.count == 2 { let st = HotKey.shared.change(code: p[0], mods: p[1], label: "J"); efeLog("hk deneme dönüşü=\(st) şimdiki=\(HotKey.shared.display) kayıtlı=\(HotKey.shared.isRegistered)") }
        case "hkhold":   // aynı süreçte ⌃⌘J'yi ayrı bir kayıtla tutar: sonraki "hk 38 4352" çakışma hatası vermeli
            var r: EventHotKeyRef?
            let st = RegisterEventHotKey(38, UInt32(cmdKey | controlKey), EventHotKeyID(signature: 0x7a7a7a7a, id: 9), GetApplicationEventTarget(), 0, &r)
            efeLog("hkhold dönüşü=\(st)")
        case "hkreset": efeLog("hkreset dönüşü=\(HotKey.shared.resetToDefault()) şimdiki=\(HotKey.shared.display)")
        case "maclarfake":   // sahte sayfadan köprüye maclar iletisi (biri geçersiz url, biri geçmiş tarih)
            let d = Int((Date().timeIntervalSince1970 + 3 * 86400) * 1000)
            let old = Int((Date().timeIntervalSince1970 - 5 * 86400) * 1000)
            main.debugEval("webkit.messageHandlers.efeScore.postMessage({type:'maclar',items:[{id:'tur.1:401888227',url:'#mac=tur.1:401888227',date:\(d),title:'Eyupspor – Galatasaray',subtitle:'Süper Lig · 12 Aralık Cmt 19:00',keywords:['Eyupspor','Galatasaray','EYU','GAL','Süper Lig','efeScore']},{id:'x',url:'javascript:alert(1)',date:\(d),title:'Kötü',subtitle:'x',keywords:[]},{id:'o',url:'#mac=tur.1:111',date:\(old),title:'Eski maç Galatasaray',subtitle:'x',keywords:['Galatasaray']}]})")
        case "hash":   // location.hash değerini günlüğe yaz
            main.debugEval("location.hash", log: true)
        case "drag":   // drag <x> <y>: pencere içi nokta (y yukarıdan)
            let p = (parts.count > 1 ? parts[1] : "").split(separator: " ").compactMap { Double($0) }
            if p.count == 2 { main.debugDragCheck(x: CGFloat(p[0]), y: CGFloat(p[1])) }
        case "chromeinfo": main.debugChromeInfo()
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }
}
#endif
