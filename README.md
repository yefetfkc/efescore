# efeScore

Futbol, NBA ve NHL maçlarını **canlı skor, maç ayrıntısı, puan durumu, takım ve oyuncu sayfalarıyla** tek ekranda
toplayan, Türkçe ve İngilizce kullanılabilen bir skor uygulaması. Tarayıcıda açılır, telefona uygulama gibi yüklenir;
isteğe bağlı olarak **favori takımın gol attığında telefona bildirim** gönderir. Yanında bir **Mac uygulaması**
(menü çubuğunda canlı skor) ve bir **Raycast eklentisi** de var.

Veri ESPN'in herkese açık uçlarından gelir; hesap, reklam, izleyici ya da kişisel veri yoktur.

![Maçlar](docs/screenshots/maclar.jpg)

## Özellikler

**Maçlar**
- **Gün şeridi:** dün, bugün, yarın ve ileri-geri günler; Canlı ve Favorilerim süzgeçleri.
- **Ligler:** varsayılan olarak Süper Lig, Premier Lig, Bundesliga, Serie A, Eredivisie, Şampiyonlar Ligi, Avrupa Ligi,
  NBA ve NHL. Ayarlardan La Liga, Ligue 1, Primeira Liga, Championship, MLS ve WNBA açılabilir.
- **Düzenleme:** spor dallarını sürükleyip sırala, katla; istemediğin ligi ya da maçı gizle.
- **Canlı güncelleme:** skorlar 30 saniyede bir yenilenir; favori takımın gol atınca kısa bir ses çalar (kapatılabilir).
- **Maç merkezi:** 2-4 canlı maçı yan yana izle; telefon yan çevrilince kendiliğinden açılır.
- **Takvim:** favori takımlarının maçlarını aylık takvimde gör.

**Maç ayrıntısı**
- Futbolda **Olaylar, İstatistik, Kadrolar, Bilgi**; basketbol ve buz hokeyinde **Özet, İstatistik, Oyuncular, Bilgi**.
- Maç özeti, **skorun seyri grafiği**, goller, kartlar ve oyuncu değişiklikleri, saha dizilimi.
- Karşılıklı geçmiş, stadyum, seyirci, hakem; maç öncesinde son form ve sakatlar.
- **Paylaşım görseli:** skor, logolar ve golcülerle 1200×675 PNG (telefonda paylaşım menüsü, Mac'te İndirilenler).

**Lig, takım ve oyuncu**
- **Lig:** Puan durumu (genel / iç saha / deplasman / son 5, canlı maçlarla anlık), Krallık, Takım istatistikleri,
  Fikstür ve Haberler. Avrupa kupalarında **eleme ağacı** ve **UEFA ülke puanı**.
- **İhtimaller:** şampiyonluk, Avrupa ve küme düşme olasılıkları, puan durumundan 10.000 sezon simülasyonuyla
  cihazda hesaplanır (bahis oranı değildir).
- **Takım:** sezon özeti, seriler ("16 maçtır gol atıyor"), form, sıradaki maç, kadro, haberler; kulüp bilgisi Wikidata'dan.
- **Oyuncu:** sezon ve kariyer istatistikleri, maç günlüğü, başka bir oyuncuyla karşılaştırma.
- **Arama** (`⌘K` ya da `/`): takım, lig ve oyuncu; Türkçe karakterlere duyarsız.

**Her yerde**
- **Telefona yükleme (PWA):** ana ekrana eklenir, alt sekme çubuğuyla açılır.
- **Çevrimdışı:** bağlantı yoksa son görülen veri gösterilir.
- **Tema:** Sistem, Açık, Koyu ve Siyah. **Dil:** Türkçe ve English.
- **Klavye:** `⌘K` / `/` arama, `⌘R` yenile, `←` `→` gün değiştir, `T` bugün, `Esc` geri.

**Gol bildirimi** (isteğe bağlı, sunucuda açılır)
- Favori takımların maçları için: **maç başladı, gol, gol iptal, kırmızı kart, maç sonu** ve **15 dakika kala hatırlatma**.
- Bildirime dokununca ilgili maç açılır. iPhone'da ana ekrana eklenmiş uygulamada çalışır.
- Favoriler cihazlar arasında **eşitlenir**: değişiklikler ekleme/çıkarma olarak gönderilir, sunucu sırayla birleştirir.

## Ekran görüntüleri

| Maç ayrıntısı | Puan durumu |
| --- | --- |
| ![Maç ayrıntısı](docs/screenshots/mac.jpg) | ![Puan durumu](docs/screenshots/tablo.jpg) |

| Takım sayfası (açık tema) |
| --- |
| ![Takım sayfası](docs/screenshots/takim.jpg) |

## Telefonda

| Maçlar | Maç ayrıntısı | Puan durumu | Takım |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/maclar-telefon.jpg" alt="Telefonda maçlar"> | <img src="docs/screenshots/mac-telefon.jpg" alt="Telefonda maç ayrıntısı"> | <img src="docs/screenshots/tablo-telefon.jpg" alt="Telefonda puan durumu"> | <img src="docs/screenshots/takim-telefon.jpg" alt="Telefonda takım sayfası"> |

*Ekran görüntüleri boş bir kurulumdan, herkese açık maç verisiyle alınmıştır; kişisel veri içermez.*

## Mac uygulaması (`mac/`)

Sitenin yerli bir pencerede açılan Swift sarmalayıcısı (macOS 13+, Apple Silicon).

- **Menü çubuğu:** favori takımının canlı maçının kısa skoru; tıklayınca canlı favoriler, tema ve hızlı ayarlar.
- **Genel kısayol:** varsayılan `⌃⌘S` ile pencereyi aç/gizle (Ayarlar'dan değiştirilebilir).
- **Bildirimler:** maç başladı, gol ve maç sonu için macOS bildirimi.
- **Ayarlar:** girişte açılma, Dock'ta gösterme, her zaman üstte, yakınlaştırma, gol sesi.
- `efescore://mac/<lig>:<maç>` adresleriyle doğrudan maç açma.

Derlemek için Xcode Komut Satırı Araçları yeterli:

```bash
# önce mac/Info.plist içindeki EFEServerURL'yi kendi sunucunun adresiyle değiştir
# (varsayılan http://127.0.0.1:8765, yani bu bilgisayarda çalışan sunucu)
cd mac
bash derle.sh          # efeScore.app depo kökünde oluşur
bash derle.sh --kur    # ayrıca /Applications'a kurar
```

Uygulama yerel olarak imzalanır (ad-hoc); ilk açılışta Finder'da sağ tık → Aç demen gerekebilir.

## Raycast eklentisi (`raycast/`)

"efeScore: Maç Ara" komutu Mac uygulamasının yazdığı maç listesinde (canlı, sıradaki, son sonuçlar) arar;
Enter ile maçı uygulamada açar. Mac uygulaması gerektirir.

```bash
cd raycast && npm install && npm run dev
```

## Kendin çalıştır

### En basit yol (Python 3.9+, ek kurulum yok)

```bash
cd web
python3 serve.py        # → http://127.0.0.1:8765
```

Bu hâliyle canlı skorlar, maç/lig/takım/oyuncu sayfaları ve favoriler (tarayıcıda saklanır) çalışır.
Gol bildirimi ve favori eşitleme kapalıdır.

### Docker ile (bildirim ve eşitleme açık)

```bash
cp .env.example .env    # PUSH_SUB'a kendi sitenin https adresini yaz
docker compose up -d --build
```

Uygulama `127.0.0.1:8765` üzerinde çalışır. Telefon bildirimleri **https** gerektirdiği için yayına almak üzere önüne
bir ters vekil (reverse proxy) ya da tünel (ör. Cloudflare Tunnel) koy. Bildirim anahtarı ilk açılışta kendiliğinden
üretilir ve `efescore-veri` biriminde saklanır.

| Değişken | Açıklama |
| --- | --- |
| `PUSH_SUB` | Bildirim servislerine bildirilen iletişim adresi. Apple `mailto:...invalid` adreslerini reddeder; kendi sitenin `https://` adresini yaz. |
| `PUSH_ORIGIN` | İsteğe bağlı. Bildirim/eşitleme isteklerinin geleceği ek adres. Uygulamanın kendi adresi her zaman kabul edilir. |
| `PUSH_DIR` | Bildirim verisinin klasörü. Docker'da `/data`; verilmezse bildirim ve eşitleme kapalıdır. |
| `HOST`, `PORT` | Dinlenen adres ve kapı. Varsayılan `127.0.0.1` ve `8765`. |

> **Önemli — bildirimi açtıysan erişim denetimi zorunlu.** efeScore **tek kişilik** bir uygulamadır; hesap sistemi
> yoktur. Bildirim ve eşitleme açıkken uygulama korumasız bir adreste yayınlanırsa, adrese ulaşan herkes
> favori listeni görüp değiştirebilir, bildirim aboneliği ekleyerek (en çok 20) senin aboneliklerine yer bırakmayabilir
> ve favori takımlarının bildirimlerini alabilir. Bu yüzden önüne mutlaka bir erişim denetimi koy
> (ör. Cloudflare Access ya da ters vekilde parola). Yalnız canlı skor kullanacaksan bildirimi kapalı tut
> (`PUSH_DIR` verme).

## Güvenlik

- Sunucu **açık vekil değildir**: yalnız izin verilen ESPN ve UEFA uçlarına, sıkı yol kalıplarıyla istek aktarır;
  diğer her istek reddedilir.
- Yalnız sitenin kendi dosyaları sunulur (beyaz liste); kaynak kod, bildirim verisi ve klasör listesi HTTP'den görünmez.
- Yazma istekleri yalnız JSON olarak ve aynı kökenden kabul edilir; bu, tarayıcı üzerinden başka sitelerin
  tetiklediği isteklere (CSRF) karşı korur, doğrudan gelen isteklere karşı değil (bunun için yukarıdaki erişim
  denetimi gerekir). Gövde 16 KB ile sınırlı.
- Bildirim abonelikleri yalnız bilinen bildirim servislerine (Apple, Google, Mozilla, Microsoft) gider; en çok 20 abonelik,
  abonelik başına 80 takım.
- Bildirim anahtarı ve abonelikler yalnız sahibinin okuyabileceği dosyalarda (`0600`) durur; depoda anahtar yoktur.
- Önbellek bellek sınırlıdır (en çok 400 kayıt / 48 MB); aynı anda gelen aynı istekler ESPN'e tek istek olarak gider.
- Docker kabı salt okunur dosya sistemi, yetkisiz kullanıcı ve 256 MB bellek sınırıyla çalışır.
- Analitik, reklam ya da dış betik yoktur.

## Teknolojiler

JavaScript (tek dosyalık arayüz, çerçevesiz) · Python (standart kütüphane) · Web Push (pywebpush) · Service Worker ·
Swift (AppKit, WebKit, SwiftUI) · Raycast API (TypeScript, React) · Docker

## Proje yapısı

```
web/index.html            Uygulamanın tamamı: arayüz, tasarım ve davranış
web/sw.js                 Çevrimdışı çalışma ve bildirim gösterimi
web/serve.py              Sunucu: dosyalar, ESPN/UEFA aktarımı, ortak önbellek
web/bildirim.py           Gol bildirimi ve favori eşitleme (PUSH_DIR verilince yüklenir)
web/manifest.webmanifest  Telefona yükleme bilgileri, simgeler
mac/                      Mac uygulaması (Swift) ve derleme betiği
raycast/                  Raycast eklentisi
Dockerfile, docker-compose.yml, .env.example
```

## Kaynaklar

- Maç verisi: ESPN'in herkese açık uçları; UEFA ülke puanları: UEFA. Kulüp bilgileri: Wikidata (CC0).
- Bu proje ESPN, UEFA ya da liglerle bağlantılı değildir; logolar ve adlar sahiplerine aittir.
