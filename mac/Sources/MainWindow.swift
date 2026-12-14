import AppKit
import WebKit

/// Sunucu adresi yalnız Info.plist'teki EFEServerURL anahtarından okunur.
enum Config {
    static let serverURL: URL = {
        let s = Bundle.main.infoDictionary?["EFEServerURL"] as? String ?? ""
        #if EFE_DEBUG
        if let o = ProcessInfo.processInfo.environment["EFESCORE_SERVER_URL"], let u = URL(string: o), u.host != nil { return u }
        #endif
        guard let u = URL(string: s), u.host != nil else { fatalError("Info.plist'te EFEServerURL yok ya da geçersiz.") }
        return u
    }()
}

func efeLog(_ msg: String) {
    NSLog("efeScore: %@", msg)
    let dir = NSHomeDirectory() + "/Library/Logs"
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(msg)\n"
    if let h = FileHandle(forWritingAtPath: dir + "/efeScore.log") {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.write(toFile: dir + "/efeScore.log", atomically: true, encoding: .utf8)
    }
}

/// Sayfanın karşılamadığı tuşlarda (ör. kaydırılacak yer yokken yön tuşları) macOS'un "yanlış tuş" bip sesini çalma.
final class QuietWindow: NSWindow {
    override func noResponder(for eventSelector: Selector) {
        if eventSelector == #selector(NSResponder.keyDown(with:)) { return }
        super.noResponder(for: eventSelector)
    }
}

final class MainWindowController: NSWindowController, WKNavigationDelegate, WKUIDelegate,
                                  WKScriptMessageHandler, NSWindowDelegate {
    private(set) var webView: WKWebView!
    private let errorView = ErrorView()
    private var pendingHash: String?
    private var askedNotifyPermission = false
    /// Sayfanın üst çubuğunun yüksekliği (CSS pikseli) ve içindeki tıklanabilir alanlar.
    /// Sayfa "chrome" iletisi göndermediyse (giriş/hata sayfası) üstteki 28 px sürüklenebilir, düğmeler standart yerde kalır.
    private var chromeReported = false
    private var headerHeight: CGFloat = 28
    private var clickableRects: [NSRect] = []
    private var dragMonitor: Any?
    /// Pencere gizliyken sayfa zamanlayıcıları yavaşlar: favori maçları güncel tutmak için 30 sn'de bir sayfayı dürt.
    private var hiddenTimer: Timer?
    /// Trafik ışıklarının ilk (standart) yerleri; sayfa üst çubuk bildirmediğinde buraya dönülür.
    private var stdLights: (container: NSRect, origins: [NSPoint])?

    convenience init() {
        let window = QuietWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "efeScore"
        window.minSize = NSSize(width: 820, height: 560)
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        // Yerel Mac görünümü: ayrı başlık çubuğu yok; sayfa pencerenin en üstüne uzanır.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        self.init(window: window)
        window.delegate = self
        applyWindowBackground()
        build()
        // Konum ve boyut hatırlanır; kayıt yoksa (ilk açılış) ekrana sığan makul boyutta, ortada açılır.
        let restored = window.setFrameAutosaveName("efeScoreAnaPencere")
        let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if !restored || !area.intersects(window.frame) {
            let w = min(1100, area.width * 0.8), h = min(740, area.height * 0.85)
            window.setContentSize(NSSize(width: w, height: h))
            window.center()
        }
        window.level = Prefs.shared.alwaysOnTop ? .floating : .normal
        NotificationCenter.default.addObserver(forName: Prefs.didChange, object: nil, queue: .main) { [weak self] n in
            self?.prefChanged(n.userInfo?["key"] as? String ?? "")
        }
        // Tema "Sistem" iken macOS açık/koyu değişince pencere rengi de değişsin.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
                                                            object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.applyWindowBackground() }
        }
    }

    /// Pencere arka planı sayfanın temasına yakın olur (açılışta beyaz parlama olmasın).
    private func applyWindowBackground() {
        let dark: Bool
        switch Prefs.shared.theme {
        case .light: dark = false
        case .dark, .black: dark = true
        case .system: dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        let c: NSColor
        switch Prefs.shared.theme {
        case .black: c = NSColor(calibratedWhite: 0, alpha: 1)
        default: c = dark ? NSColor(calibratedRed: 0.102, green: 0.102, blue: 0.110, alpha: 1)    // #1a1a1c
                          : NSColor(calibratedRed: 0.965, green: 0.965, blue: 0.969, alpha: 1)    // #f6f6f7
        }
        window?.backgroundColor = c
    }

    // MARK: Ayarların uygulanması

    private func prefChanged(_ key: String) {
        switch key {
        case "alwaysOnTop": window?.level = Prefs.shared.alwaysOnTop ? .floating : .normal
        case "zoomPercent": webView.pageZoom = CGFloat(Prefs.shared.zoomPercent / 100); layoutTrafficLights()
        case "theme", "goalSound":
            if key == "theme" { applyWindowBackground() }
            if !Prefs.shared.syncingFromPage { pushState() }
        default: break
        }
    }

    /// Tema ve gol sesini sayfaya iletir (sayfa köprüyü tanımlamışsa).
    func pushState() {
        let obj: [String: Any] = ["theme": Prefs.shared.theme.rawValue, "sound": Prefs.shared.goalSound]
        guard let data = try? JSONSerialization.data(withJSONObject: obj), let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.efeScoreNative && window.efeScoreNative.apply(\(json))", completionHandler: nil)
    }

    // MARK: Pencere

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if Prefs.shared.closeHides { sender.orderOut(nil) } else { NSApp.terminate(nil) }
        return false
    }

    // MARK: Başlık çubuğu: pencere düğmeleri ve sürükleme

    /// Trafik ışıklarını sayfanın üst çubuğunun dikey ortasına hizalar (sayfa üst çubuk bildirmediyse standart yer).
    func layoutTrafficLights() {
        guard let win = window, !win.styleMask.contains(.fullScreen),
              let close = win.standardWindowButton(.closeButton),
              let mini = win.standardWindowButton(.miniaturizeButton),
              let zoom = win.standardWindowButton(.zoomButton),
              let titlebar = close.superview, let container = titlebar.superview else { return }
        let buttons = [close, mini, zoom]
        if stdLights == nil { stdLights = (container.frame, buttons.map { $0.frame.origin }) }
        guard let std = stdLights else { return }
        if !chromeReported {
            var f = container.frame
            f.size.height = std.container.height
            f.origin.y = win.frame.height - f.size.height
            if container.frame != f { container.frame = f }
            titlebar.frame = container.bounds
            for (i, b) in buttons.enumerated() where b.frame.origin != std.origins[i] { b.setFrameOrigin(std.origins[i]) }
            return
        }
        let bar = max(28, headerHeight * CGFloat(webView?.pageZoom ?? 1))
        var f = container.frame
        f.size.height = bar
        f.origin.y = win.frame.height - bar
        if container.frame != f { container.frame = f }
        titlebar.frame = container.bounds
        let spacing: CGFloat = 20
        let x0: CGFloat = 20
        for (i, b) in buttons.enumerated() {
            let o = NSPoint(x: x0 + CGFloat(i) * spacing, y: (bar - b.frame.height) / 2)
            if b.frame.origin != o { b.setFrameOrigin(o) }
        }
    }

    /// Pencere noktası üst çubuğun boş alanındaysa true (sürükleme/çift tık bölgesi).
    func isDragPoint(css: NSPoint) -> Bool {
        headerHeight > 0 && css.y >= 0 && css.y < headerHeight && !clickableRects.contains(where: { $0.contains(css) })
    }

    private func cssPoint(_ windowPoint: NSPoint) -> NSPoint? {
        guard let wv = webView else { return nil }
        let p = wv.convert(windowPoint, from: nil)
        let zoom = CGFloat(wv.pageZoom)
        return NSPoint(x: p.x / zoom, y: (wv.isFlipped ? p.y : wv.bounds.height - p.y) / zoom)
    }

    /// Üst çubuğun boş alanından pencere sürüklenir, çift tıklanınca büyütülür
    /// (Sistem Ayarları'ndaki "başlık çubuğuna çift tıklayınca" tercihine uyar).
    private func installDragMonitor() {
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            guard let self, let win = self.window, e.window === win, let wv = self.webView,
                  !win.styleMask.contains(.fullScreen), wv.magnification == 1,
                  let hit = win.contentView?.superview?.hitTest(e.locationInWindow),
                  hit.isDescendant(of: wv) || hit.isDescendant(of: self.errorView),
                  let css = self.cssPoint(e.locationInWindow), self.isDragPoint(css: css) else { return e }
            if e.clickCount == 2 {
                let action = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleActionOnDoubleClick"] as? String
                switch action {
                case "Minimize": win.miniaturize(nil)
                case "None": break
                default: win.zoom(nil)
                }
            } else {
                win.performDrag(with: e)
            }
            return nil
        }
    }

    func windowDidResize(_ notification: Notification) { layoutTrafficLights() }
    func windowDidEnterFullScreen(_ notification: Notification) {
        webView.evaluateJavaScript("document.documentElement.classList.add('efe-fullscreen')", completionHandler: nil)
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        webView.evaluateJavaScript("document.documentElement.classList.remove('efe-fullscreen')", completionHandler: nil)
    }
    func windowDidExitFullScreen(_ notification: Notification) { layoutTrafficLights() }

    func windowDidBecomeKey(_ notification: Notification) {
        layoutTrafficLights()
        // Bildirim izni: pencere öne gelip uygulama etkin olunca iste (görünmeden reddedilmesin).
        guard !askedNotifyPermission, Prefs.shared.notifyMac else { return }
        askedNotifyPermission = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { Notifier.shared.requestIfNeeded() }
    }

    private func build() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // kalıcı çerez/oturum (Cloudflare Access)
        config.preferences.isElementFullscreenEnabled = true
        config.applicationNameForUserAgent = "efeScoreMac/1.0 Safari/605.1.15"
        let ucc = WKUserContentController()
        ucc.add(WeakScriptHandler(self), name: "efeScore")
        config.userContentController = ucc

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.pageZoom = CGFloat(Prefs.shared.zoomPercent / 100)
        webView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 13.3, *) { webView.isInspectable = true }

        let container = NSView()
        container.wantsLayer = true
        for v in [webView!, errorView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                v.topAnchor.constraint(equalTo: container.topAnchor),
                v.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }
        errorView.isHidden = true
        errorView.onRetry = { [weak self] in self?.reload() }
        window?.contentView = container
        installDragMonitor()
        hiddenTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, let win = self.window, let wv = self.webView else { return }
            if !win.isVisible || !win.occlusionState.contains(.visible) {
                wv.evaluateJavaScript("window.efeScoreNative && window.efeScoreNative.tick && window.efeScoreNative.tick()", completionHandler: nil)
            }
        }
        hiddenTimer?.tolerance = 5
        layoutTrafficLights()
    }

    // MARK: Gezinme

    func loadHome() { load(Config.serverURL) }

    private func load(_ url: URL) {
        errorView.isHidden = true
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        webView.load(req)
    }

    /// Yenile; sayfa hiç yüklenmediyse (hata ekranı) ana adresi yeniden dene.
    func reload() {
        if webView.url == nil || !errorView.isHidden { loadHome() } else { errorView.isHidden = true; webView.reload() }
    }

    func goBack() { if webView.canGoBack { webView.goBack() } }
    func goForward() { if webView.canGoForward { webView.goForward() } }

    func bringToFront() {
        showWindow(nil)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Bildirimdeki adresin #parçasını (ör. #mac=...) sayfaya uygular.
    func applyHash(from urlString: String) {
        guard let fragment = URLComponents(string: urlString)?.fragment, !fragment.isEmpty else { return }
        let hash = "#" + fragment
        if webView.url == nil || webView.isLoading || !errorView.isHidden { pendingHash = hash; return }
        runHash(hash)
    }

    private func runHash(_ hash: String) {
        let data = try? JSONSerialization.data(withJSONObject: [hash])
        let arr = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        webView.evaluateJavaScript("location.hash = \(arr.dropFirst().dropLast()); location.hash") { result, error in
            efeLog("location.hash ayarlandı: \(result as? String ?? "?")\(error.map { " hata=\($0.localizedDescription)" } ?? "")")
        }
    }

    private func isInternal(_ url: URL?) -> Bool {
        guard let url else { return false }
        guard let host = url.host?.lowercased() else { return ["about", "blob", "data"].contains(url.scheme ?? "") }
        return host == Config.serverURL.host?.lowercased() || host.hasSuffix(".cloudflareaccess.com")
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, !isInternal(url), navigationAction.targetFrame?.isMainFrame != false {
            if ["http", "https", "mailto"].contains(url.scheme ?? "") { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        // Sunucu ya da Cloudflare 5xx dönerse sade hata sayfası göster.
        if navigationResponse.isForMainFrame, let http = navigationResponse.response as? HTTPURLResponse, http.statusCode >= 500 {
            errorView.show("Sunucu şu an yanıt vermiyor (\(http.statusCode)).")
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        errorView.isHidden = true
        // Yeni belge: sayfa üst çubuğunu yeniden bildirene dek standart düzen.
        if chromeReported { chromeReported = false; headerHeight = 28; clickableRects = []; layoutTrafficLights() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pushState()
        if window?.styleMask.contains(.fullScreen) == true {
            webView.evaluateJavaScript("document.documentElement.classList.add('efe-fullscreen')", completionHandler: nil)
        }
        if let h = pendingHash { pendingHash = nil; runHash(h) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }

    private func fail(_ error: Error) {
        let ns = error as NSError
        // İptal edilenler (ör. dış bağlantıyı tarayıcıya vermek) hata sayılmaz.
        if ns.code == NSURLErrorCancelled || ns.domain == "WebKitErrorDomain" { return }
        errorView.show("Bağlanılamadı: \(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    // target=_blank ve window.open
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if isInternal(url) { webView.load(navigationAction.request) } else { NSWorkspace.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = message; a.runModal(); completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message
        a.addButton(withTitle: "Tamam"); a.addButton(withTitle: "Vazgeç")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }

    // MARK: Köprü: sayfa → uygulama

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // Yalnız ana çerçeveden ve kendi alan adlarımızdan gelen iletiler.
        guard message.frameInfo.isMainFrame, isInternal(message.frameInfo.request.url),
              let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "notify":
            let nTitle = body["title"] as? String ?? "efeScore", nBody = body["body"] as? String ?? ""
            Notifier.shared.post(title: nTitle, body: nBody, url: body["url"] as? String ?? "")
            LiveStore.shared.matchEnded(title: nTitle, body: nBody, url: body["url"] as? String ?? "")
        case "live":
            let raw = body["items"] as? [[String: Any]] ?? []
            let items = raw.compactMap { d -> LiveItem? in
                guard let short = d["short"] as? String else { return nil }
                var it = LiveItem(id: "\(d["id"] ?? short)", short: short, detail: d["detail"] as? String ?? "",
                                  url: d["url"] as? String ?? "", fav: d["fav"] as? Bool ?? false)
                it.favSide = d["favSide"] as? String
                it.home = (d["home"] as? NSNumber)?.intValue
                it.away = (d["away"] as? NSNumber)?.intValue
                it.state = d["state"] as? String
                return it
            }
            LiveStore.shared.update(items)
        case "saveImage":
            saveImage(name: body["name"] as? String ?? "", base64: body["data"] as? String ?? "")
        case "maclar":
            MatchFeed.shared.handle(body)
        case "chrome":
            chromeReported = true
            headerHeight = CGFloat((body["header"] as? NSNumber)?.doubleValue ?? 0)
            clickableRects = (body["rects"] as? [[NSNumber]] ?? []).compactMap { r in
                r.count == 4 ? NSRect(x: r[0].doubleValue, y: r[1].doubleValue, width: r[2].doubleValue, height: r[3].doubleValue) : nil
            }
            layoutTrafficLights()
        case "state":
            Prefs.shared.fromPage { p in
                if let t = (body["theme"] as? String).flatMap(AppTheme.init(rawValue:)), t != p.theme { p.theme = t }
                if let s = body["sound"] as? Bool, s != p.goalSound { p.goalSound = s }
            }
        default: break
        }
    }

    // MARK: Görsel kaydet

    /// Maç kartını doğrudan ~/Downloads'a yazar; ad çakışırsa " (2)" ekler. Yalnız PNG kabul edilir.
    private func saveImage(name: String, base64: String) {
        var ok = false, final = ""
        defer {
            let js = "window.efeScoreSaved && window.efeScoreSaved(\(jsString(final)), \(ok))"
            webView?.evaluateJavaScript(js, completionHandler: nil)
        }
        guard base64.utf8.count < 60_000_000, let data = Data(base64Encoded: base64),
              data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { efeLog("görsel: geçersiz veri"); return }
        var base = (name as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        if base.hasPrefix(".") || base.isEmpty { base = "efeScore" + base }
        if !base.lowercased().hasSuffix(".png") { base += ".png" }
        guard let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let stem = (base as NSString).deletingPathExtension
        var url = dl.appendingPathComponent(base), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = dl.appendingPathComponent("\(stem) (\(n)).png"); n += 1 }
        do {
            try data.write(to: url, options: .withoutOverwriting)
            ok = true; final = url.lastPathComponent
            // Dock'taki İndirilenler yığını zıplasın (Safari indirmeleri gibi)
            DistributedNotificationCenter.default().post(name: Notification.Name("com.apple.DownloadFileFinished"), object: url.path)
            efeLog("görsel kaydedildi: \(url.path) (\(data.count) bayt)")
        } catch { efeLog("görsel kaydedilemedi: \(error.localizedDescription)") }
    }

    private func jsString(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        let a = String(decoding: d, as: UTF8.self)
        return String(a.dropFirst().dropLast())
    }

    // MARK: Hesap

    /// Yalnız sunucu alan adının ve cloudflareaccess.com'un çerez/verilerini siler, sayfayı yeniden yükler.
    func signOut(done: @escaping () -> Void) {
        MatchFeed.shared.clear()
        let store = WKWebsiteDataStore.default()
        let host = (Config.serverURL.host ?? "").lowercased()
        func ours(_ domain: String) -> Bool {
            let d = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return d == host || host.hasSuffix("." + d) || d.hasSuffix("." + host)
                || d == "cloudflareaccess.com" || d.hasSuffix(".cloudflareaccess.com")
        }
        store.httpCookieStore.getAllCookies { cookies in
            let group = DispatchGroup()
            for c in cookies where ours(c.domain) { group.enter(); store.httpCookieStore.delete(c) { group.leave() } }
            store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
                // Kayıt adı kayıtlı alan adıdır (ör. üst alan adı); yalnız bizimkilerle eşleşenler silinir.
                let mine = records.filter { ours($0.displayName) }
                group.enter()
                store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: mine) { group.leave() }
                group.notify(queue: .main) {
                    efeLog("oturum kapatıldı: \(cookies.filter { ours($0.domain) }.count) çerez, \(mine.count) veri kaydı silindi")
                    self.loadHome()
                    done()
                }
            }
        }
    }

    func clearCache(done: @escaping () -> Void) {
        let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {
            efeLog("önbellek temizlendi")
            self.webView.reload()
            done()
        }
    }

    #if EFE_DEBUG
    /// Sürükleme kararını günlüğe yazar: pencere içi (x, y) noktası için (y yukarıdan, pencere noktası).
    func debugDragCheck(x: CGFloat, y: CGFloat) {
        guard let win = window, let cv = win.contentView else { return }
        let wp = NSPoint(x: x, y: cv.frame.height - y)
        let css = cssPoint(wp)
        let hit = win.contentView?.superview?.hitTest(wp)
        let inWeb = hit.map { $0.isDescendant(of: webView) || $0.isDescendant(of: errorView) } ?? false
        let drag = inWeb && css.map { isDragPoint(css: $0) } == true
        efeLog("sürükleme-kontrol nokta=(\(x),\(y)) css=\(css.map { "(\(Int($0.x)),\(Int($0.y)))" } ?? "?") sonuç=\(drag ? "SÜRÜKLE" : "TIKLAMA")")
    }
    func debugChromeInfo() {
        guard let win = window else { return }
        var lines = ["pencere=\(win.frame.size) bildirildi=\(chromeReported) header=\(headerHeight) rects=\(clickableRects.count) zoom=\(webView.pageZoom)"]
        for (n, t) in [("kapat", NSWindow.ButtonType.closeButton), ("küçült", .miniaturizeButton), ("büyüt", .zoomButton)] {
            if let b = win.standardWindowButton(t) {
                let r = b.convert(b.bounds, to: nil)
                lines.append("\(n): üstten x=\(Int(r.minX))..\(Int(r.maxX)) y=\(Int(win.frame.height - r.maxY))..\(Int(win.frame.height - r.minY)) (pencere noktası)")
            }
        }
        efeLog("chrome-bilgi " + lines.joined(separator: " | "))
    }
    func debugEval(_ js: String, log: Bool = false) {
        webView.evaluateJavaScript(js) { r, e in efeLog("hata ayıklama js sonucu: \(r.map { "\($0)" } ?? "-") hata=\(e?.localizedDescription ?? "yok")") }
    }
    func debugLoadFakePage() {
        let html = "<body style='font:20px sans-serif;background:#222;color:#fff'><h2>Sahte efeScore sayfası</h2><pre id=o>bekliyor</pre><script>window.efeScoreNative={apply:function(o){document.getElementById('o').innerText='apply: '+JSON.stringify(o)}};</script></body>"
        webView.loadHTMLString(html, baseURL: nil)
    }
    #endif
}

/// WKUserContentController betik işleyicisini güçlü tutar; döngüyü kırmak için aracı.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}

// MARK: - Hata ekranı

final class ErrorView: NSView {
    var onRetry: (() -> Void)?
    private let label = NSTextField(wrappingLabelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedRed: 0.078, green: 0.078, blue: 0.086, alpha: 1).cgColor
        let title = NSTextField(labelWithString: "Bağlantı kurulamadı")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.textColor = .white
        label.textColor = NSColor(white: 1, alpha: 0.65)
        label.alignment = .center
        label.preferredMaxLayoutWidth = 420
        let button = NSButton(title: "Tekrar dene", target: self, action: #selector(retry))
        button.bezelStyle = .rounded
        button.keyEquivalent = "\r"
        let stack = NSStackView(views: [title, label, button])
        stack.orientation = .vertical
        stack.spacing = 14
        stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ message: String) {
        label.stringValue = message + "\nİnternet bağlantını kontrol edip tekrar dene."
        isHidden = false
    }

    @objc private func retry() { onRetry?() }
}
