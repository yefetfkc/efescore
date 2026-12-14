#!/usr/bin/env python3
"""efeScore yerel sunucusu: klasörü yayınlar, /api/ isteklerini ESPN'e aktarır.
Kullanım: python3 serve.py  →  http://127.0.0.1:8765
"""
import gzip, http.server, json, os, re, time, urllib.request, urllib.error

PORT = int(os.environ.get("PORT", 8765))
Q = r"(\?[A-Za-z0-9=&._-]*)?$"
# Yalnız belirli ESPN uçları aktarılır (açık vekil olmasın): önek → (hedef, izinli yol kalıbı)
ROUTES = {
    "/api/site/": ("https://site.api.espn.com/apis/site/v2/sports/",
                   re.compile(r"^(soccer|basketball|hockey)/(?!\.)[a-z0-9._]+/(scoreboard|summary|standings|news|teams|injuries|teams/\d+(/schedule|/roster|/statistics)?)" + Q)),
    "/api/table/": ("https://site.api.espn.com/apis/v2/sports/",
                    re.compile(r"^(soccer|basketball|hockey)/(?!\.)[a-z0-9._]+/standings" + Q)),
    "/api/v3/": ("https://site.api.espn.com/apis/site/v3/sports/",
                 re.compile(r"^(basketball/nba|hockey/nhl)/leaders" + Q)),
    "/api/core/": ("https://sports.core.api.espn.com/v2/sports/",
                   re.compile(r"^soccer/leagues/(?!\.)[a-z0-9._]+/seasons/\d{4}/(types/\d+/leaders|types/\d+/teams/\d+/statistics|athletes/\d+)" + Q)),
    # Oyuncu araması: yalnız query (kısa), limit ≤ 10, type=player
    "/api/search/": ("https://site.web.api.espn.com/apis/common/v3/search",
                     re.compile(r"^\?query=[A-Za-z0-9%._~+-]{1,90}(&limit=([1-9]|10))?(&type=player)?$")),
    # Oyuncu sayfası: futbolda lig fark etmez (all), basketbol yalnız NBA, buz hokeyi yalnız NHL
    "/api/ath/": ("https://site.web.api.espn.com/apis/common/v3/sports/",
                  re.compile(r"^(soccer/(?!\.)[a-z0-9._-]{1,40}|basketball/(nba|wnba)|hockey/nhl)/athletes/\d{1,10}(/overview|/gamelog)?$")),
    # UEFA ülke katsayıları (resmî comp.uefa.com): yalnız yıl ve sayfa (1-3) değişir, geri kalanı sabit
    "/api/uefa/": ("https://comp.uefa.com/v2/coefficients?coefficientType=MEN_ASSOCIATION&coefficientRange=OVERALL&pageSize=20&language=EN&seasonYear=",
                   re.compile(r"^20\d\d&page=[1-3]$")),
}


# Ağır ve sık değişmeyen uçlar (takım istatistikleri, sakatlar) sunucuda 30 dk saklanır
SLOW = re.compile(r"/statistics|^(basketball|hockey)/[a-z]+/injuries")
# Ortak önbellek: Mac, telefon ve bildirim servisi aynı veriyi tek ESPN isteğiyle alır.
# Süre veri türüne göre: canlı skorlar kısa, tablolar ve kadrolar uzun.
TTL_RULES = [
    (SLOW, 1800),
    (re.compile(r"^20\d\d&page=[1-3]$"), 21600),          # UEFA ülke puanları: günde birkaç kez değişir
    (re.compile(r"/scoreboard\?dates=\d{6}$"), 300),            # aylık fikstür (eleme ağacı)
    (re.compile(r"/(scoreboard|summary)"), 12),
    (re.compile(r"/(standings|leaders|teams/\d+/roster|news)|/athletes/|types/\d+/leaders"), 600),
    (re.compile(r"/teams/\d+/schedule|/teams(\?|$)"), 300),
    (re.compile(r"^\?query="), 3600),
]
def ttl_for(rest):
    for rx, t in TTL_RULES:
        if rx.search(rest):
            return t
    return 30
import threading
_INFLIGHT, _IL, _CL = {}, threading.Lock(), threading.Lock()


def cache_put(ck, body):
    """Kapta bellek sınırı 256 MB: önbellek en çok 400 kayıt ve toplam 48 MB (en eski önce atılır)."""
    if len(body) > 8 << 20:
        return
    with _CL:
        CACHE.pop(ck, None)
        size = sum(len(v[1]) for v in CACHE.values())
        while CACHE and (len(CACHE) >= CACHE_MAX or size + len(body) > 48 << 20):
            size -= len(CACHE.pop(next(iter(CACHE)))[1])
        CACHE[ck] = (time.time(), body)


def cache_get(ck, ttl):
    hit = CACHE.get(ck)
    return hit[1] if hit and time.time() - hit[0] < ttl else None   # aynı anda gelen aynı istekler ESPN'e bir kez gider
CACHE, CACHE_TTL, CACHE_MAX = {}, 1800, 400

STATIC = {"/", "/index.html", "/sw.js", "/manifest.webmanifest", "/icon.svg", "/icon-light.svg",
          "/icon.png", "/icon-192.png", "/icon-512.png", "/favicon-koyu.png", "/favicon-acik.png", "/favicon.ico"}
HOST = os.environ.get("HOST", "127.0.0.1")

# Gol bildirimi (yalnız sunucuda: PUSH_DIR verilmiş ve pywebpush kurulu ise)
push = None
if os.environ.get("PUSH_DIR"):
    try:
        import bildirim as push
    except ImportError:
        push = None


class H(http.server.SimpleHTTPRequestHandler):
    timeout = 20   # yavaş ya da asılı kalan bağlantılar iş parçacığını tutmasın
    extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map,
                      ".webmanifest": "application/manifest+json", ".js": "text/javascript", ".svg": "image/svg+xml", ".ico": "image/x-icon"}

    def end_headers(self):
        if not self.path.startswith("/api/"):
            self.send_header("Cache-Control", "no-cache")   # güncellemeler hemen görünsün
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        super().end_headers()

    def do_GET(self):
        for pre, (base, safe) in ROUTES.items():
            if self.path.startswith(pre):
                return self.proxy(base, safe, self.path[len(pre):])
        if self.path == "/sync/favs":
            return self.json(*push.get_favs()) if push else self.send_error(404)
        if self.path == "/push/key":
            return self.json(200, {"key": push.public_key()}) if push else self.send_error(404)
        # Yalnız sitenin kendi dosyaları sunulur (betikler, klasör listesi yok)
        if self.path.split("?")[0].split("#")[0] not in STATIC:
            return self.send_error(404)
        return super().do_GET()

    def do_POST(self):
        acts = {"/push/sub": "subscribe", "/push/unsub": "unsubscribe", "/push/test": "test", "/sync/favs": "set_favs"}
        act = acts.get(self.path)
        if not push or not act:
            return self.send_error(404)
        # Yalnız sitenin kendisinden gelen JSON istekleri (başka siteden tetiklenmesin)
        host = self.headers.get("Host", "")
        allowed = {f"https://{host}", f"http://{host}"} | ({os.environ["PUSH_ORIGIN"]} if os.environ.get("PUSH_ORIGIN") else set())
        if self.headers.get("Origin") not in allowed \
                or not (self.headers.get("Content-Type") or "").startswith("application/json"):
            return self.send_error(403)
        try:
            n = int(self.headers.get("Content-Length") or 0)
            if not 0 < n <= 16384:
                return self.send_error(413)
            body = json.loads(self.rfile.read(n))
            if not isinstance(body, dict):
                raise ValueError
        except Exception:
            return self.send_error(400)
        code, out = getattr(push, act)(body)
        self.json(code, out)

    def json(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_HEAD(self):
        return self.send_error(405)

    def proxy(self, base, safe, rest):
        if not safe.fullmatch(rest):
            return self.send_error(400)
        # site.api bazı ağlardan (ör. VPN) 403 verebiliyor; aynı veri ESPN'in site.web.api adresinde de var
        ck = base + rest
        ttl = ttl_for(rest)
        hit = CACHE.get(ck)
        if hit and time.time() - hit[0] < ttl:
            return self.reply(200, hit[1])
        with _IL:
            ev = _INFLIGHT.get(ck)
            mine = ev is None
            if mine:
                ev = _INFLIGHT[ck] = threading.Event()
        if not mine:   # başka bir istek zaten çekiyor: onu bekle, sonucunu kullan
            ev.wait(20)
            hit = CACHE.get(ck)
            if hit and time.time() - hit[0] < ttl + 5:
                return self.reply(200, hit[1])
        try:
            return self._fetch(base, rest, ck)
        finally:
            if mine:
                with _IL:
                    _INFLIGHT.pop(ck, None)
                ev.set()

    def _fetch(self, base, rest, ck):
        bases = [base] + ([base.replace("://site.api.", "://site.web.api.")] if "://site.api." in base else [])
        for b in bases:
            try:
                hdr = {"Accept": "application/json"}
                if "comp.uefa.com" in b:
                    hdr["User-Agent"] = "efeScore/1.0"   # UEFA, Python'un varsayılan kimliğini 403 ile reddediyor
                req = urllib.request.Request(b + rest, headers=hdr)
                with urllib.request.urlopen(req, timeout=15) as r:
                    body, code = r.read(16 << 20), r.status
            except urllib.error.HTTPError as e:
                body, code = e.read(), e.code
            except Exception:
                body, code = None, 502
            if code != 403:
                break
        if body is None:
            return self.send_error(502)
        if body[:2] == b"\x1f\x8b":   # ESPN bazı yanıtları sıkıştırılmış verir
            try:
                body = gzip.decompress(body)
                if len(body) > 64 << 20:
                    return self.send_error(502)
            except Exception:
                return self.send_error(502)
        if code == 200:
            cache_put(ck, body)
        self.reply(code, body)

    def reply(self, code, body):
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    os.chdir(os.path.dirname(os.path.abspath(__file__)))
    if push:
        push.cache = (cache_get, cache_put)   # bildirim servisi de aynı önbelleği kullanır
        push.init()
    print(f"efeScore: http://127.0.0.1:{PORT}")
    http.server.ThreadingHTTPServer((HOST, PORT), H).serve_forever()
