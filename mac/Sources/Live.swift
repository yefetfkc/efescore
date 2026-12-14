import AppKit
import Combine

struct LiveItem: Identifiable, Equatable {
    let id: String
    let short: String
    let detail: String
    let url: String
    let fav: Bool
    // Sayfadan gelebilecek isteğe bağlı alanlar (yoksa eski davranış).
    var favSide: String? = nil   // "home" | "away" | "both"
    var home: Int? = nil
    var away: Int? = nil
    var state: String? = nil     // "in" | "post"
}

enum MatchOutcome { case win, loss, draw, unknown }

/// Bitmiş favori maç: menü çubuğunda ve açılır pencerede kısa süre "MS" olarak görünür.
struct FinishedMatch: Identifiable, Equatable {
    let id: String
    var short: String
    let url: String
    var outcome: MatchOutcome
    let until: Date
}

/// Menü çubuğunda gösterilecek yazı ve rengi (nil renk: varsayılan).
struct StatusHeadline {
    let text: String
    let color: NSColor?
}

/// Sayfanın "live" iletisiyle gönderdiği canlı maç listesi; gol ve maç sonu izleme.
final class LiveStore: ObservableObject {
    static let shared = LiveStore()
    @Published private(set) var items: [LiveItem] = []
    @Published private(set) var finished: [FinishedMatch] = []
    @Published private(set) var tick = 0   // yalnız süre dolunca yazıyı yenilemek için

    private var goalUntil: [String: Date] = [:]
    private var timer: Timer?

    #if EFE_DEBUG
    // Test için süreleri kısaltır: EFESCORE_FINAL_SECS, EFESCORE_GOAL_SECS.
    private static func secs(_ k: String, _ def: Double) -> Double {
        ProcessInfo.processInfo.environment[k].flatMap(Double.init) ?? def
    }
    private let finalSeconds = LiveStore.secs("EFESCORE_FINAL_SECS", 600)
    private let goalSeconds = LiveStore.secs("EFESCORE_GOAL_SECS", 60)
    #else
    private let finalSeconds: Double = 600   // MS gösterimi: 10 dk
    private let goalSeconds: Double = 60     // gol rengi: 60 sn
    #endif

    private static let scoreRE = try! NSRegularExpression(pattern: "^(.*?)\\s*(\\d+)\\s*[-–:]\\s*(\\d+)\\s*(.*)$")

    private func key(_ i: LiveItem) -> String { i.url.isEmpty ? i.id : i.url }

    /// Skor: önce home/away alanları, yoksa "GS 1-0 FB" yazısından.
    private func score(_ i: LiveItem) -> (Int, Int)? {
        if let h = i.home, let a = i.away { return (h, a) }
        return Self.parseScore(i.short)
    }

    private static func parseScore(_ s: String) -> (Int, Int)? {
        guard let m = scoreRE.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let h = Range(m.range(at: 2), in: s).flatMap({ Int(s[$0]) }),
              let a = Range(m.range(at: 3), in: s).flatMap({ Int(s[$0]) }) else { return nil }
        return (h, a)
    }

    /// "GS 1-0 FB" yazısındaki skoru değiştirir (eşleşmezse olduğu gibi bırakır).
    private static func replaceScore(_ s: String, _ h: Int, _ a: Int) -> String {
        guard let m = scoreRE.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let l = Range(m.range(at: 1), in: s), let r = Range(m.range(at: 4), in: s) else { return s }
        return [String(s[l]), "\(h)-\(a)", String(s[r])].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func outcome(_ i: LiveItem, _ sc: (Int, Int)?) -> MatchOutcome {
        guard let (h, a) = sc else { return .unknown }
        if h == a { return .draw }
        switch i.favSide {
        case "home": return h > a ? .win : .loss
        case "away": return a > h ? .win : .loss
        default: return .unknown   // "both" ya da bilgi yok: renk verme
        }
    }

    // MARK: Köprüden gelenler

    func update(_ new: [LiveItem]) {
        let now = Date()
        let prev = Dictionary(items.map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
        var live: [LiveItem] = []
        for n in new {
            let k = key(n)
            if n.state == "post" {
                if n.fav { finish(n, score: score(n)) }
                continue
            }
            live.append(n)
            finished.removeAll { $0.id == k }   // yeniden canlı oldu
            if n.fav, let p = prev[k], let a = score(p), let b = score(n), b.0 + b.1 > a.0 + a.1 {
                goalUntil[k] = now.addingTimeInterval(goalSeconds)
                efeLog("canlı: gol algılandı \(n.short)")
            }
        }
        let liveKeys = Set(live.map(key))
        for (k, p) in prev where p.fav && !liveKeys.contains(k) { finish(p, score: score(p)) }
        if live != items { items = live }
        reschedule()
    }

    /// Sayfanın "Maç sonu" / "Full time" bildirimi (skor gövdeden okunur).
    func matchEnded(title: String, body: String, url: String) {
        let t = title.lowercased()
        guard t.contains("maç sonu") || t.contains("mac sonu") || t.contains("full time") else { return }
        let sc = Self.parseScore(body)
        if let i = finished.firstIndex(where: { $0.id == url }) {   // liste önce düşmüştü: skoru güncelle
            if let (h, a) = sc { finished[i].short = Self.replaceScore(finished[i].short, h, a) }
            return
        }
        if let p = items.first(where: { key($0) == url && $0.fav }) {
            finish(p, score: sc ?? score(p))
            items.removeAll { key($0) == url }
        } else if !url.isEmpty {
            // Hiç canlı görmediğimiz maç: bildirim gövdesi gösterilir.
            let b = String(body.prefix(40))
            add(FinishedMatch(id: url, short: b, url: url, outcome: sc.map { $0.0 == $0.1 ? .draw : .unknown } ?? .unknown,
                              until: Date().addingTimeInterval(finalSeconds)))
        }
        reschedule()
    }

    private func finish(_ i: LiveItem, score sc: (Int, Int)?) {
        let k = key(i)
        guard !finished.contains(where: { $0.id == k }) else { return }
        let short = sc.map { Self.replaceScore(i.short, $0.0, $0.1) } ?? i.short
        add(FinishedMatch(id: k, short: short, url: i.url, outcome: outcome(i, sc), until: Date().addingTimeInterval(finalSeconds)))
        goalUntil[k] = nil
        efeLog("canlı: maç bitti \(short)")
    }

    private func add(_ f: FinishedMatch) { finished.append(f) }

    // MARK: Gösterim

    /// Menü çubuğu yazısı: canlı favori (gol sonrası yeşil), yoksa en son biten maç (sonuç rengiyle).
    var headline: StatusHeadline? {
        let now = Date()
        if let h = items.first(where: { $0.fav }) {
            let green = (goalUntil[key(h)] ?? .distantPast) > now
            return StatusHeadline(text: h.short, color: green ? .systemGreen : nil)
        }
        if let f = finished.last(where: { $0.until > now }) {
            let c: NSColor?
            switch f.outcome {
            case .win: c = .systemGreen
            case .loss: c = .systemRed
            case .draw: c = .secondaryLabelColor
            case .unknown: c = nil
            }
            return StatusHeadline(text: "MS " + f.short, color: c)
        }
        return nil
    }

    /// Açılır penceredeki biten maçlar (süresi dolmamış).
    var recentFinished: [FinishedMatch] { finished.filter { $0.until > Date() } }

    // MARK: Süre dolumu

    private func reschedule() {
        timer?.invalidate(); timer = nil
        let now = Date()
        let next = (finished.map(\.until) + goalUntil.values).filter { $0 > now }.min()
        guard let next else { purge(); return }
        timer = Timer.scheduledTimer(withTimeInterval: max(0.05, next.timeIntervalSince(now) + 0.05), repeats: false) { [weak self] _ in
            self?.purge(); self?.reschedule(); self?.tick += 1
        }
    }

    private func purge() {
        let now = Date()
        if finished.contains(where: { $0.until <= now }) { finished.removeAll { $0.until <= now } }
        goalUntil = goalUntil.filter { $0.value > now }
    }
}
