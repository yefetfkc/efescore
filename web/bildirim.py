"""efeScore gol bildirimi: favori takımların maçlarını izler, Web Push ile telefona bildirim yollar.

serve.py, PUSH_DIR ortam değişkeni verilmişse ve pywebpush kuruluysa bunu yükler.
Veriler (abonelikler, VAPID anahtarı) PUSH_DIR içinde, yalnız sahibinin okuyabileceği dosyalarda durur.
"""
import json, os, sys, threading, time, urllib.request, urllib.parse, base64

from py_vapid import Vapid01
from pywebpush import webpush, WebPushException

DIR = os.environ["PUSH_DIR"]
SUBS = os.path.join(DIR, "abonelikler.json")
KEY = os.path.join(DIR, "vapid.pem")
FAVS = os.path.join(DIR, "favoriler.json")
SUB_CLAIM = os.environ.get("PUSH_SUB", "mailto:bildirim@efescore.invalid")
LEAGUES = [("soccer", l) for l in ("tur.1", "eng.1", "ger.1", "ita.1", "ned.1", "uefa.champions", "uefa.europa")] + \
          [("basketball", "nba"), ("hockey", "nhl")] + \
          [("soccer", l) for l in ("esp.1", "fra.1", "por.1", "eng.2", "usa.1")] + [("basketball", "wnba")]
# Uygulamada Ayarlar > Ligler'den açılabilen ligler: yalnız favori takımı o ligde olanlar için sorgulanır (yük artmasın)
EXTRA = {"esp.1", "fra.1", "por.1", "eng.2", "usa.1", "wnba"}
_lgteams = {}       # lig -> (zaman, takım numaraları)
# Yalnız bilinen bildirim hizmetlerine gönderilir (başka adrese istek atılmasın)
PUSH_HOSTS = ("web.push.apple.com", "fcm.googleapis.com", "updates.push.services.mozilla.com", ".notify.windows.com")
MAX_SUBS, MAX_TEAMS = 20, 80

_lock = threading.Lock()
_subs = {}          # endpoint -> {"sub":…, "teams":[["soccer","132"],…], "lang":"tr"}
_state = {}         # event id -> (state, home, away, reds)
_reminded = set()   # 15 dk hatırlatması gönderilen maçlar
_started = [False]  # ilk tur bitti mi (yeniden başlatmada hatırlatma tekrar gitmesin)
_favs = {"favs": [], "updated": 0}
_vapid = None


def _write(path, data):
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(data)
    os.replace(tmp, path)


def init():
    global _vapid, _subs
    os.makedirs(DIR, mode=0o700, exist_ok=True)
    if os.path.exists(KEY):
        _vapid = Vapid01.from_file(KEY)
    else:
        _vapid = Vapid01()
        _vapid.generate_keys()
        _vapid.save_key(KEY)
        os.chmod(KEY, 0o600)
    try:
        with open(SUBS) as f:
            _subs = json.load(f)
    except Exception:
        _subs = {}
    global _favs
    try:
        with open(FAVS) as f:
            _favs = json.load(f)
    except Exception:
        _favs = {"favs": [], "updated": 0}
    threading.Thread(target=_loop, daemon=True).start()


def public_key():
    from cryptography.hazmat.primitives import serialization
    raw = _vapid.public_key.public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def _save():
    _write(SUBS, json.dumps(_subs))


def _valid_sub(s):
    try:
        ep = s["endpoint"]
        u = urllib.parse.urlsplit(ep)
        ok_host = u.hostname and any(u.hostname == h or (h.startswith(".") and u.hostname.endswith(h)) for h in PUSH_HOSTS)
        return (u.scheme == "https" and ok_host and u.netloc == u.hostname and "\\" not in ep and len(ep) < 1000
                and isinstance(s["keys"]["p256dh"], str) and isinstance(s["keys"]["auth"], str)
                and len(s["keys"]["p256dh"]) < 200 and len(s["keys"]["auth"]) < 100)
    except Exception:
        return False


def subscribe(body):
    s, teams, lang = body.get("sub"), body.get("teams"), body.get("lang", "tr")
    if not _valid_sub(s) or not isinstance(teams, list):
        return 400, {"ok": False}
    clean = []
    for t in teams[:MAX_TEAMS]:
        if (isinstance(t, list) and len(t) == 2 and t[0] in ("soccer", "basketball", "hockey", "wnba")
                and isinstance(t[1], str) and t[1].isdigit() and len(t[1]) < 10):
            clean.append([t[0], t[1]])
    with _lock:
        if s["endpoint"] not in _subs and len(_subs) >= MAX_SUBS:
            return 429, {"ok": False}
        _subs[s["endpoint"]] = {"sub": {"endpoint": s["endpoint"], "keys": {"p256dh": s["keys"]["p256dh"], "auth": s["keys"]["auth"]}},
                                "teams": clean, "lang": "en" if lang == "en" else "tr"}
        _save()
    return 200, {"ok": True, "teams": len(clean)}


FAV_RE = __import__("re").compile(r"(soccer|basketball|hockey|wnba):\d{1,9}")


def get_favs(_=None):
    with _lock:
        return 200, dict(_favs)


def set_favs(body):
    """Tek kullanıcılı favori listesi. İstemci ekleme/çıkarma işlemleri gönderir; sunucu sırayla uygular.
    Böylece iki cihazın değişiklikleri birbirini ezmez ve cihaz saatleri önemsizdir (damgayı sunucu verir)."""
    add, rem = body.get("add", []), body.get("rem", [])
    if not isinstance(add, list) or not isinstance(rem, list) or len(add) + len(rem) > 300:
        return 400, {"ok": False}
    ok = lambda l: {f for f in l if isinstance(f, str) and FAV_RE.fullmatch(f)}
    global _favs
    with _lock:
        cur = (set(_favs.get("favs", [])) | ok(add)) - ok(rem)
        if len(cur) > 300:
            return 400, {"ok": False}
        if add or rem or not _favs.get("updated"):
            _favs = {"favs": sorted(cur), "updated": max(int(time.time() * 1000), _favs.get("updated", 0) + 1)}
            _write(FAVS, json.dumps(_favs))
        return 200, dict(_favs)


def unsubscribe(body):
    ep = (body or {}).get("endpoint")
    with _lock:
        if isinstance(ep, str) and _subs.pop(ep, None):
            _save()
    return 200, {"ok": True}


def test(body):
    ep = (body or {}).get("endpoint")
    with _lock:
        rec = _subs.get(ep) if isinstance(ep, str) else None
    if not rec:
        return 404, {"ok": False}
    tr = rec["lang"] == "tr"
    ok = _send(ep, rec, {"title": "Bildirimler açık" if tr else "Notifications on", "body": "Favori takımların için gol ve maç haberleri buraya gelecek."
                    if tr else "Goals and results for your favourite teams will appear here.",
                    "tag": "test"})
    return (200, {"ok": True}) if ok else (502, {"ok": False})


def _send(ep, rec, payload):
    try:
        webpush(rec["sub"], json.dumps(payload), vapid_private_key=_vapid, vapid_claims={"sub": SUB_CLAIM}, ttl=900,
                timeout=10)
        return True
    except WebPushException as e:
        code = getattr(e.response, "status_code", None)
        print(f"bildirim gönderilemedi: {code} {(getattr(e.response, 'text', '') or '')[:120]}", file=sys.stderr, flush=True)
        if code in (404, 410):          # abonelik geçersiz: sil
            with _lock:
                if _subs.pop(ep, None):
                    _save()
    except Exception as e:
        print(f"bildirim hatası: {type(e).__name__}", file=sys.stderr, flush=True)
    return False


cache = None   # serve.py verir: (get(anahtar, sn), put(anahtar, gövde)) — siteyle ortak önbellek


def _get(url):
    if cache:
        body = cache[0](url, 12)
        if body is not None:
            try:
                return json.loads(body)
            except Exception:
                pass
    for u in (url, url.replace("://site.api.", "://site.web.api.")):
        try:
            with urllib.request.urlopen(urllib.request.Request(u, headers={"Accept": "application/json"}), timeout=15) as r:
                body = r.read(16 << 20)
            if body[:2] == b"\x1f\x8b":
                import gzip
                body = gzip.decompress(body)
            j = json.loads(body)
            if cache:   # yalnız açılmış, geçerli JSON ortak önbelleğe girer
                cache[1](url, body)
            return j
        except Exception:
            continue
    return None


def _has_fav(sport, lg, fs, want):
    hit = _lgteams.get(lg)
    if not hit or time.time() - hit[0] > 6 * 3600:
        j = _get(f"https://site.api.espn.com/apis/site/v2/sports/{sport}/{lg}/teams")
        try:
            ids = {str(t["team"]["id"]) for t in j["sports"][0]["leagues"][0]["teams"] if t.get("team")}
        except Exception:
            ids = set()
        if ids:
            _lgteams[lg] = hit = (time.time(), ids)
        elif hit:
            _lgteams[lg] = hit = (time.time() - 6 * 3600 + 300, hit[1])     # alınamadı: eskisiyle devam, 5 dk sonra yeniden dene
        else:
            return False
    return any((fs, i) in want for i in hit[1])


def _short(t):
    return t.get("shortDisplayName") or t.get("displayName") or t.get("abbreviation") or "?"


def _events(sport, lg):
    j = _get(f"https://site.api.espn.com/apis/site/v2/sports/{sport}/{lg}/scoreboard")
    out = []
    for e in (j or {}).get("events", []):
        try:
            c = e["competitions"][0]
            H = next(x for x in c["competitors"] if x["homeAway"] == "home")
            A = next(x for x in c["competitors"] if x["homeAway"] == "away")
            st = c["status"]["type"]
            if st.get("name") in ("STATUS_POSTPONED", "STATUS_CANCELED", "STATUS_ABANDONED", "STATUS_DELAYED"):
                continue
            det = c.get("details") or []
            out.append({"id": f"{sport}:{e['id']}", "eid": str(e["id"]), "lg": lg, "date": (c.get("date") or e.get("date") or "") if c.get("timeValid", True) else "",
                        "sport": sport, "state": st.get("state"),
                        "home": H, "away": A, "hs": int(H.get("score") or 0), "as": int(A.get("score") or 0),
                        "clock": c["status"].get("displayClock") or "", "detail": st.get("shortDetail") or "",
                        "reds": sum(1 for d in det if d.get("redCard")), "details": det})
        except Exception:
            continue
    return out


def _scorer(ev, team_id, n):
    """Futbolda bu takımın n. golünün atanı ve dakikası."""
    goals = [d for d in ev["details"] if d.get("scoringPlay") and str((d.get("team") or {}).get("id")) == team_id]
    if len(goals) >= n:
        d = goals[n - 1]
        who = (d.get("athletesInvolved") or [{}])[0].get("shortName") or (d.get("athletesInvolved") or [{}])[0].get("displayName") or ""
        return f"{(d.get('clock') or {}).get('displayValue', '')} {who}".strip()
    return ""


def _messages(ev, old, tr):
    h, a = ev["home"]["team"], ev["away"]["team"]
    hn, an = _short(h), _short(a)
    line = f"{hn} {ev['hs']}-{ev['as']} {an}"
    msgs = []
    pst, phs, pas, preds = old
    if pst == "pre" and ev["state"] == "in":
        msgs.append(("Maç başladı" if tr else "Kick-off", f"{hn} – {an}"))
    if ev["state"] in ("in", "post") and ev["sport"] != "basketball":
        for side, now, prev, team in (("home", ev["hs"], phs, h), ("away", ev["as"], pas, a)):
            if now > prev:
                who = _scorer(ev, str(team.get("id")), now) if ev["sport"] == "soccer" else ""
                msgs.append((("GOL! " if tr else "GOAL! ") + _short(team), line + (f" · {who}" if who else "")))
            elif now < prev:
                msgs.append(("Gol iptal" if tr else "Goal disallowed", line))
        if ev["sport"] == "soccer" and ev["reds"] > preds:
            msgs.append(("Kırmızı kart" if tr else "Red card", line))
    if pst == "in" and ev["state"] == "post":
        msgs.append(("Maç sonu" if tr else "Full time", line))
    return msgs


def _tick():
    with _lock:
        subs = dict(_subs)
    if not subs:
        return 300
    with _lock:
        gf = {tuple(f.split(":")) for f in _favs.get("favs", [])} if _favs.get("updated") else None
    # Eşitlenmiş favori listesi varsa herkes için onu kullan; yoksa aboneliğin kendi listesi
    team_sets = {ep: (gf if gf is not None else {tuple(t) for t in r["teams"]}) for ep, r in subs.items()}
    want = set().union(*team_sets.values()) if team_sets else set()
    sports = {s for s, _ in want}
    busy = False
    for sport, lg in LEAGUES:
        fs = "wnba" if lg == "wnba" else sport      # WNBA takım numaraları NBA ile çakışır: ayrı ad alanı
        if fs not in sports:
            continue
        if lg in EXTRA and not _has_fav(sport, lg, fs, want):
            continue
        for ev in _events(sport, lg):
          try:
            ids = {str(ev["home"]["team"].get("id")), str(ev["away"]["team"].get("id"))}
            if not any((fs, i) in want for i in ids):
                continue
            if ev["state"] == "in":
                busy = True
            url = f"./#mac={ev['lg']}:{ev['eid']}"
            h, a = ev["home"]["team"], ev["away"]["team"]
            if ev["state"] == "pre" and ev["date"] and ev["id"] not in _reminded:
                try:
                    left = _ts(ev["date"]) - time.time()
                except Exception:
                    left = None
                if left is not None and left < 22 * 60:
                    busy = True                      # başlangıca yakın: sık bak
                if left is not None and 0 < left <= 15 * 60 + 30:
                    _reminded.add(ev["id"])
                    mins = max(1, round(left / 60))
                    for ep, rec in (subs.items() if _started[0] else ()):
                        if any((fs, i) in team_sets[ep] for i in ids):
                            tr = rec["lang"] == "tr"
                            _send(ep, rec, {"title": (f"{mins} dk sonra başlıyor" if tr else f"Starts in {mins} min"),
                                            "body": f"{_short(h)} – {_short(a)}", "tag": ev["id"] + ":pre", "url": url})
            cur = (ev["state"], ev["hs"], ev["as"], ev["reds"])
            old = _state.get(ev["id"])
            _state[ev["id"]] = cur
            if old is None or old == cur:
                continue
            for ep, rec in subs.items():
                if not any((fs, i) in team_sets[ep] for i in ids):
                    continue
                for title, body in _messages(ev, old, rec["lang"] == "tr"):
                    _send(ep, rec, {"title": title, "body": body, "tag": ev["id"] + ":" + title, "url": url})
          except Exception as e:
            print(f"maç işlenemedi: {type(e).__name__}", file=sys.stderr, flush=True)
    _started[0] = True
    return 30 if busy else 60


def _ts(iso):
    from datetime import datetime
    return datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp()


def _loop():
    while True:
        try:
            wait = _tick()
        except Exception:
            wait = 60
        time.sleep(wait)
