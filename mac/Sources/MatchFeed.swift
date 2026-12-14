import Foundation

/// Sayfanın "maclar" iletisindeki maçları Raycast eklentisi için
/// ~/Library/Application Support/efeScore/maclar.json dosyasına yazar.
final class MatchFeed {
    static let shared = MatchFeed()
    private static let urlPattern = try! NSRegularExpression(pattern: "^#mac=[\\w.\\-]+:\\w+$")
    private static let idPattern = try! NSRegularExpression(pattern: "^[\\w.\\-]+:\\w+$")
    private let queue = DispatchQueue(label: "efescore.maclar")
    private var dir: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/efeScore") }
    private var file: URL { dir.appendingPathComponent("maclar.json") }

    /// "#mac=tur.1:401888227" biçimi dışındaki adresler reddedilir.
    static func validURL(_ s: String) -> Bool {
        s.count <= 120 && urlPattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// efescore://mac/<lig>:<id> -> "#mac=<lig>:<id>" (geçersizse nil).
    static func hash(fromSchemeURL u: URL) -> String? {
        guard u.scheme == "efescore", u.host == "mac", u.user == nil, u.port == nil, u.query == nil, u.fragment == nil else { return nil }
        let id = String(u.path.dropFirst())
        guard u.path.hasPrefix("/"), id.count <= 100,
              idPattern.firstMatch(in: id, range: NSRange(id.startIndex..., in: id)) != nil else { return nil }
        return "#mac=" + id
    }

    private func str(_ v: Any?, max: Int) -> String? {
        guard let s = v as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t.count > max ? nil : t
    }

    /// Sayfadan gelen iletiyi doğrulayıp dosyayı baştan yazar.
    func handle(_ body: [String: Any]) {
        guard let raw = body["items"] as? [Any], raw.count <= 200 else {
            efeLog("maclar: ileti reddedildi (öğe listesi yok ya da 200'den fazla)")
            return
        }
        var items: [[String: Any]] = []
        var seen = Set<String>()
        var rejected = 0
        let now = Date().timeIntervalSince1970 * 1000
        for case let d as [String: Any] in raw {
            guard let url = d["url"] as? String, Self.validURL(url), !seen.contains(url),
                  let title = str(d["title"], max: 200),
                  let ms = (d["date"] as? NSNumber)?.doubleValue, ms.isFinite, ms > 0, ms < 4_102_444_800_000,
                  ms + 86_400_000 >= now else { rejected += 1; continue }
            var item: [String: Any] = ["id": url.dropFirst(5), "url": url, "date": Int64(ms), "title": title]
            if let sub = str(d["subtitle"], max: 200) { item["subtitle"] = sub }
            item["keywords"] = (d["keywords"] as? [Any] ?? []).prefix(20).compactMap { str($0, max: 60) }
            seen.insert(url)
            items.append(item)
        }
        if rejected > 0 { efeLog("maclar: \(rejected) öğe doğrulamadan geçmedi") }
        write(["updated": Int64(now), "items": items], count: items.count)
    }

    private func write(_ obj: [String: Any], count: Int) {
        queue.async {
            do {
                try FileManager.default.createDirectory(at: self.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: self.dir.path)
                let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
                let tmp = self.dir.appendingPathComponent("maclar.json.tmp")
                try? FileManager.default.removeItem(at: tmp)
                guard FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                    efeLog("maclar: geçici dosya yazılamadı"); return
                }
                _ = try FileManager.default.replaceItemAt(self.file, withItemAt: tmp)
                efeLog("maclar: \(count) maç yazıldı")
            } catch { efeLog("maclar: yazma hatası \(error.localizedDescription)") }
        }
    }

    /// Oturum kapatılınca dosya silinir.
    func clear() {
        queue.async {
            try? FileManager.default.removeItem(at: self.file)
            efeLog("maclar: dosya silindi")
        }
    }
}
