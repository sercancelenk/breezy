<div align="center">

<img src="docs/icon.png" alt="Breezy" width="96" />

# Breezy

**Mac'ini güvenle ferahlat.**

Gereksiz dosyaları bulur, silince ne olacağını açıklar ve yalnızca senin onayınla Çöp Kutusu'na taşır.<br/>
Dosyalarının içeriği okunmaz, verilerin bu Mac'ten çıkmaz.

![macOS 26](https://img.shields.io/badge/macOS-26-black?logo=apple)
![Swift 6.2](https://img.shields.io/badge/Swift-6.2-orange?logo=swift)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-blue)
![Tests](https://img.shields.io/badge/tests-208%20passing-brightgreen)
![Privacy](https://img.shields.io/badge/telemetry-none-success)
[![License: MIT](https://img.shields.io/badge/license-MIT-lightgrey)](LICENSE)

[**İndir**](https://github.com/sercancelenk/breezy/releases/latest) · [Özellikler](#özellikler) · [Kurulum](#kurulum) · [Gizlilik](#gizlilik-ve-güvenlik) · [Mimari](#mimari) · [Tanıtım sayfası](docs/index.html)

<img src="docs/images/overview-dark.webp" alt="Breezy ana ekran" width="900" />

</div>

> 🇬🇧 **English summary:** Breezy is a native, privacy-first macOS cleanup app (SwiftUI, macOS 26). It finds caches, logs, build artifacts, stale Downloads/Documents and large forgotten items; explains what happens if you delete each one; and only ever moves things to the Trash after you approve. It also warns you when your disk fills up and lists the apps using the most memory. It makes no network connections unless you enable the optional AI advisor, which only ever sees redacted paths and sizes. Download the signed and notarized `.dmg` from [Releases](https://github.com/sercancelenk/breezy/releases/latest), or build from source with `scripts/make-app.sh`.

---

## İçindekiler
1. [Neden Breezy?](#neden-breezy)
2. [Özellikler](#özellikler)
3. [Nasıl çalışır?](#nasıl-çalışır)
4. [Gizlilik ve güvenlik](#gizlilik-ve-güvenlik)
5. [Ne taranır? Kurallar](#ne-taranır-kurallar)
6. [Güven seviyesi ve "silersen ne olur" analizi](#güven-seviyesi-ve-silersen-ne-olur-analizi)
7. [AI danışmanı ve sağlayıcı ayarı](#ai-danışmanı-ve-sağlayıcı-ayarı)
8. [Kurulum](#kurulum)
9. [Tam Disk Erişimi](#tam-disk-erişimi)
10. [Kaynaktan derleme](#kaynaktan-derleme)
11. [Mimari](#mimari)
12. [Geliştirme](#geliştirme)
13. [Sınırlar ve yol haritası](#sınırlar-ve-yol-haritası)
14. [SSS](#sss)
15. [Lisans](#lisans)

---

## Neden Breezy?
Mac'ler zamanla doluyor: uygulama önbellekleri, loglar, `node_modules`, Maven/Gradle çıktıları, Xcode derleme dosyaları, unutulmuş yedekler ve onlarca GB'lık model/imaj dosyaları. Bunları elle bulmak zahmetli, otomatik temizleyicilere güvenmek ise riskli: *neyi sildiğini ve silince ne olacağını* çoğu söylemez, çoğu da verini bir sunucuya gönderir.

Breezy üç şeye odaklanır:
- **Güvenlik:** Kalıcı silme yok, korunan klasörler asla silinemez, her silmeden önce önizleme.
- **Açıklama:** Her bulgu için "geri gelir mi, uygulama bozulur mu, kişisel verin olabilir mi" yorumu.
- **Gizlilik:** Her şey yerelde. İsteğe bağlı AI yalnızca yol ve boyut görür ve her gönderimi sen onaylarsın.

## Özellikler
- **Akıllı tarama:** Önbellekler, loglar, Homebrew, Xcode, geliştirici çıktıları (`node_modules`, `target`, `build`, `.next`, `Pods`…), Gradle, Cargo ve npm gibi araçların ortak önbellekleri, iPhone/iPad yedekleri ve İndirilenler'deki kurulum dosyaları. Yalnızca güvenli olduğu bilinenler önerilir.
- **Gerçek proje yaşı:** Bir projenin çıktısı, projenin tamamında (kaynak kodu, git ve IDE izleri dahil) uzun süredir hiçbir dosya değişmediyse önerilir. Kartta kaç gündür değişmediği yazar.
- **Ana sayfa:** Diskin bir manzara olarak çizilir; her parçanın genişliği gerçek boyutudur. Altında tek dokunuşla tarama kısayolları, en çok yer kaplayanlar, kararını bekleyenler, son temizlik ve durum kutuları vardır.
- **Son tarama hatırlanır:** Uygulamayı yeniden açınca önceki sonuçlar tarihiyle görünür. Yalnızca bilgidir; temizlemek için yeniden taranır.
- **Gerçek disk durumu:** Boş alan, dosyaların, temizlenebilir alan ve macOS'in gerektiğinde açabileceği alan ayrı ayrı gösterilir. Çöp Kutusu boşaltılınca gerçek fark söylenir.
- **Belgeler, Masaüstü, İndirilenler ve Büyük dosyalar:** Ev klasörü tek geçişte ölçülür; her klasör içindeki her şeyin toplamını gösterir (`du` ile aynı). Klasörü tek satırda sil ya da açıp içinden seç. "90 günden eski" ve "1 yıldır değişmemiş" öğeler ayrı listelenir.
   Büyük dosyalar sayfasında eşik 100 MB / 500 MB / **1 GB** / 5 GB. Hiçbiri kendiliğinden seçilmez; Fotoğraf kitaplığı, video kitaplığı ve git deposunun içi bölünmez.
- **Gruplu kenar çubuğu:** Sayfalar *Dosyalarım*, *Temizlenebilir* ve *Araçlar* altında toplanır; her satırda ölçülen boyut yazar.
- **Kategori bazlı tarama:** Kenar çubuğunda bir kategori seç → **"Bu kategoriyi tara"**; diğer sonuçlar ve seçimler korunur.
- **Son temizlikler ve geri alma:** Taşınanlar listelenir ve tek düğmeyle eski yerine konur; orada başka bir öğe varsa üzerine yazılmaz.
- **Disk dolu uyarısı:** Disk doluluğu %70'e ulaşırsa macOS bildirimi gönderir. Günde 3 kez (09:00, 14:00, 20:00) bir LaunchAgent kontrol eder, uygulama kapalıyken de çalışır. Tarama yapmaz, yalnızca sistemin toplam/kullanılan alan değerini okur.
- **Çalışan uygulamalar:** Kenar çubuğunda **Araçlar → Çalışan uygulamalar**; en çok bellek kullanan uygulamaları listeler. **Kapat** uygulamadan nazikçe kapanmasını ister, **Zorla kapat** onay sonrası anında sonlandırır. Finder, Dock ve Breezy'nin kendisi listelenmez.
- **"Silersen ne olur?" analizi:** Her bulguda geri gelme durumu (kendiliğinden / komutla / geri gelmez), risk ve açıklama. Bilinen uygulamalar için (JetBrains, Chrome, Spotify, Playwright, CocoaPods…) uygulamaya özel notlar.
- **AI danışmanı (isteğe bağlı):** Toplu iyileştirme veya her kartta **"AI'a sor"**. Anthropic, OpenAI uyumlu (Ollama, LiteLLM, Azure…) veya şirket içi özel HTTP LLM.
- **Güvenli temizlik:** Onay ekranı tam yolu, dosya sayısını ve uyarıları gösterir. Her öğe taşınmadan hemen önce yeniden sınanır: değişmişse, uygulaması açıksa ya da içinde korunan bir yer varsa nedeni yazılarak atlanır. iCloud ile eşitlenenler ayrı onay ister.
- **Ufuk görünümü:** Gökyüzü, tepeler ve deniz renkleri; açık ve koyu mod (Ayarlar → Görünüm: Sistem / Açık / Koyu).

## Nasıl çalışır?
```
Tara → Kurallar → Bulgular → (isteğe bağlı) AI görüşü → Sen seçersin → Önizleme → Güvenlik geçidi → Çöp Kutusu
```
1. **Tara:** Kural motoru bilinen yerleri, tek geçişli gezgin de bütün ev klasörünü paralel tarar. Başka disklere geçilmez, iCloud'daki dosyalar indirilmez.
2. **Bulgular:** Her bulgu yol, boyut, kategori, güven, gerekçe ve etki bilgisi taşır.
3. **Seç:** Yalnızca güvenli olduğu bilinen ve geri gelen öğeler önceden seçilir. Kişisel dosyalar, tanınmayan önbellekler ve geri gelmeyenler asla.
4. **Önizleme:** Onay penceresi tam listeyi ve riskli öğeleri vurgular.
5. **Son kontrol:** `SafetyGate` ve `Cleaner`, taşımadan hemen önce her öğenin yerini, kimliğini, içeriğini ve açık uygulamaları tekrar doğrular.
6. **Çöp Kutusu:** `NSWorkspace.recycle`; alan, Çöp Kutusu'nu boşaltınca açılır.

## Gizlilik ve güvenlik
Bu bölümdeki her taahhüt kodda doğrulanabilir.

| Taahhüt | Kodda nerede |
|---|---|
| AI kapalıyken **ağ bağlantısı yok** (yalnızca senin başlattığın "Bağlantıyı test et" bir "ping" isteği gönderir). Ağa yalnızca `AI` modülündeki `URLSessionHTTPClient` çıkar; başka hiçbir modül `URLSession` kullanmaz. Telemetri, analitik, hesap yok. | `Sources/AI/AIProvider.swift` |
| AI'a yalnızca **gizlenmiş yol (`~/…`), boyut (MB), kategori, yaş (gün), kural güveni/gerekçesi/etkisi** gider. | `Sources/AI/AIPrompt.swift` |
| **Dosyalarının içeriği okunmaz.** Yalnızca ad, yer, boyut, tarih ve klasör listesi gibi bilgilere bakılır; bir işaret dosyasının var olup olmadığı sorulur, içi açılmaz. Breezy'nin okuduğu tek dosyalar kendi ayarları, temizlik geçmişi ve son taramasının özetidir (yol, boyut, tarih ve kategori; yalnızca senin okuyabildiğin bir dosyada, Mac'inde). Kaynak koda dosya okuyan bir çağrı eklenirse test düşer. | `Tests/CleanerCoreTests/PrivacyPromiseTests.swift` |
| Gönderilecek metin **önizlenir ve sen onaylamadan gitmez**; önizleme gönderilen **metnin** (sistem + kullanıcı prompt'u) birebir aynısıdır; model adı, `max_tokens` gibi istek parametreleri ve ekstra başlıklar önizlemede yer almaz. | `AIPrompt.preview`, `Sheets.swift` |
| **API key yalnızca macOS Keychain'de** (`CleanerApp.ai`). Ayar dosyasında, loglarda ya da hata metinlerinde yer almaz. "Ekstra header'lar" ve gövde şablonu ayar dosyasında düz metin saklanır; bu yüzden `Authorization`, `x-api-key` gibi kimlik başlıkları kabul edilmez. Sorgu-parametresi kimlik doğrulaması anahtarı URL'ye koyar; mümkünse Bearer/başlık kullan. | `Sources/Preferences/SecretStore.swift` |
| **Kalıcı silme yok.** Yalnızca `NSWorkspace.recycle` (Çöp Kutusu). | `Sources/Cleaning/` |
| **Korunan yollar silinemez:** ev dizini, `Desktop/Documents/Downloads/Pictures/Movies/Music/Library` kökleri, `Library/Caches`, `Library/Logs`, `Library/Application Support`, `.Trash`; ayrıca `.ssh`, `.gnupg`, `Library/Keychains`, iCloud (`Mobile Documents`), `Messages` alt ağaçları. Semboller çözülür, ev dizini dışı reddedilir. | `Sources/Safety/SafetyGate.swift` |
| AI güveni kuralın verdiğinin **en fazla bir seviye** üstüne çıkarabilir (tekrar çalıştırmada da), etkiyi yalnızca **kötüleştirebilir**, yeni yol üretemez. | `Sources/AI/AIScorer.swift` |

Yerel bir modelle (ör. Ollama) AI'ı kullanırsan **hiçbir veri Mac'inden çıkmaz**.

## Ne taranır? Kurallar
| Kategori | Kaynak | Varsayılan güven |
|---|---|---|
| Uygulama önbellekleri | `~/Library/Caches/*` (Homebrew hariç; JetBrains sürüm sürüm), Slack, VS Code ve Cursor'ın veri klasöründeki önbellekleri, `~/Library/Containers/*/Data/Library/Caches/*` | Tanınan uygulamalar önerilir; tanınmayanlar ve geri gelmeyen veri tutanlar (ör. JetBrains) sana sorulur |
| Log dosyaları | `~/Library/Logs/*` | Yüksek |
| Homebrew | `~/Library/Caches/Homebrew` | Yüksek |
| Xcode | DerivedData, CoreSimulator Caches (yüksek), iOS DeviceSupport (orta), Archives (**düşük**, geri gelmez) | değişir |
| Geliştirici çıktıları | Yanında proje dosyası olan `node_modules`, `target`, `build`, `.gradle`, `.build`, `.next`, `.turbo`, `.dart_tool`, `Pods`, `venv`/`.venv`, `.tox`; ayrıca `__pycache__`, `.pytest_cache`, `.mypy_cache`, `.ruff_cache` | Proje 90 gündür (kendiliğinden geri gelende 30) değişmediyse ve içeriği aracın ürettiği adlardan belliyse önerilir. Sanal ortamlar, hazır uygulama paketi (`.app`, `.dmg`, `.apk`…) ya da tanınmayan dosya içeren klasörler sana sorulur |
| Geliştirici önbellekleri | `~/.gradle` (`caches`, `wrapper/dists`), `~/.cargo` (`registry`, `git`), `~/.npm/_cacache` | 30 gündür kullanılmadıysa önerilir |
| | `~/.m2/repository`, `~/Library/pnpm/store`, `~/go/pkg/mod`, `~/.npm/_npx`, `~/.cache/*` | Sana sorulur; nedeni kartında yazar |
| Cihaz yedekleri | `Library/Application Support/MobileSync/Backup/*` | Orta (geri gelmez) |
| Kurulum dosyaları | `~/Downloads` içinde `.dmg`, `.pkg`, `.iso`, `.ipsw` | Düşük/orta |
| Belgeler, Masaüstü, İndirilenler | Klasörün bütün içeriği, büyükten küçüğe | Kişisel; hiçbir zaman seçili gelmez |
| Büyük dosyalar | Ev klasöründe eşiği aşan dosya ve klasörler, iç içe olanlar bir kez | Hiçbir zaman seçili gelmez |

Geliştirici çıktısı taraması `Ayarlar → Tarama`'daki proje köklerinde yapılır (varsayılan: `Developer`, `development`, `Projects`, `workspace(s)`, `src`, `code`, `Documents`, `Desktop`, `IdeaProjects`, `PycharmProjects`, `WebstormProjects`, `GolandProjects`, `AndroidStudioProjects`, `GitHub`, `git`, `repos` içinden var olanlar). Hariç tutulan bir yolun altındaki her şey de hariç sayılır.

## Güven seviyesi ve "silersen ne olur" analizi
Bunlar iki ayrı sorudur:

- **Öneri (Önerilir / Sen karar ver / Korunuyor):** "Bunu silsem olur mu?" Yalnızca yüksek güvenli, tanınan ve geri gelen öğeler önerilir ve seçili gelir. Diğerlerinde neden sana bırakıldığı yazar.
- **Geri gelme ve risk:** "Silersem ne olur?"
  - *Kendiliğinden geri gelir* (örn. uygulama önbelleği) — ilk açılış yavaşlayabilir.
  - *Komutla geri gelir* (örn. `node_modules` → `npm install`) — internet gerekebilir.
  - *Geri gelmez* (örn. Xcode Archives, cihaz yedeği, kendi dosyaların) — asla otomatik seçilmez.
  - *Kullanıcı verisi olabilir* — Belgeler, Masaüstü, İndirilenler, Filmler, Müzik ve Resimler altındakiler, uygulama verileri ve git depoları.

Kurallar bu bilgiyi deterministik olarak verir; AI yalnızca kuralın bilmediği öğelerde yorum ekler ve kuralın uyarılarını gevşetemez.

## AI danışmanı ve sağlayıcı ayarı
`Ayarlar (⌘,) → AI` bölümünde profil ekle:

| Profil | Ne için | Varsayılanlar |
|---|---|---|
| **Claude (Anthropic)** | Anthropic API | `https://api.anthropic.com`, `/v1/messages`, başlık `x-api-key`, `anthropic-version: 2023-06-01` |
| **OpenAI uyumlu** | Ollama, LM Studio, LiteLLM, Azure OpenAI, şirket geçitleri | `http://localhost:11434`, `/v1/chat/completions`, Bearer |
| **Özel HTTP** | Şirket içi LLM platformu (host + model + API key verir) | Kendi gövde şablonun ve yanıt yolun |

- **Kimlik doğrulama:** Bearer token, özel başlık veya sorgu parametresi.
- **Özel HTTP gövde şablonu:** `{{model}}`, `{{system}}`, `{{prompt}}` yer tutucuları (tırnak içinde, JSON-güvenli doldurulur). Yanıt metni için bir JSON yolu verilir, örn. `output.text` veya `choices.0.message.content`.
- **Anahtar:** Alana yapıştır → **Kaydet** (ya da başarılı **Bağlantıyı test et**; test başarılıysa anahtar kaydedilir ve AI açılır).
- **Kullanım:** Taramadan sonra **"AI ile iyileştir"** (en büyük 40 belirsiz öğe) veya bir kartta **"AI'a sor"**. Her ikisinde de önce gönderilecek metin gösterilir; cevap aynı pencerede görünür. Profil yoksa/kapalıysa neden olduğu söylenir.
- Hata olursa kural tabanlı sonuçlar kalır; uygulama AI olmadan tam çalışır.

## Kurulum
Gereksinim: **macOS 26** (Apple Silicon veya Intel).

1. **[Breezy.dmg](https://github.com/sercancelenk/breezy/releases/latest/download/Breezy.dmg)** dosyasını indirip aç.
2. Breezy'yi **Applications** klasörüne sürükle ve oradan başlat.
3. Tam Disk Erişimi ver (aşağıda).

Uygulama Developer ID ile imzalı ve Apple tarafından onaylı (notarized). Dosyayı doğrulamak istersen [sürüm sayfasındaki](https://github.com/sercancelenk/breezy/releases/latest) `Breezy.dmg.sha256` ile: `shasum -a 256 -c Breezy.dmg.sha256`.

**Güncelleme:** Breezy'den çık, yeni `.dmg`'deki uygulamayı Applications'a sürükle ve **Değiştir** de. Ayarların ve izinlerin korunur. Daha önce kaynaktan derlediysen ilk geçişte imza değişir: Tam Disk Erişimi'ni yeniden ver, macOS Anahtar Zinciri izni sorarsa **Her Zaman İzin Ver** de.

Ayarlar: `~/Library/Application Support/CleanerApp/settings.json` (anahtar içermez).

## Tam Disk Erişimi
`~/Library` altındaki bazı klasörleri okuyabilmek için uygulamaya **Tam Disk Erişimi** ver:

`Sistem Ayarları → Gizlilik ve Güvenlik → Tam Disk Erişimi → +` ile `.app`'i ekle, sonra uygulamayı yeniden aç. Verilmezse uygulama bunu söyler ve taranabilen yerlerle çalışır. İndirilen sürümde izin güncellemelerde kalır. Kaynaktan derlenen ad-hoc imzalı sürümde imza her derlemede değiştiği için izin tekrar istenebilir.

## Kaynaktan derleme
Gereksinimler: **macOS 26**, **Xcode 26.3** (Swift 6.2).

```bash
git clone https://github.com/sercancelenk/breezy.git && cd breezy
swift build -q          # derle
swift test -q           # 88 test
scripts/make-app.sh     # evrensel (arm64 + x86_64) release derle, build/Breezy.app üret (ad-hoc imza)
open build/Breezy.app
```

**Applications klasörüne koymak için:**
```bash
ditto build/Breezy.app /Applications/Breezy.app
open /Applications/Breezy.app
```

> Ad-hoc imzalı uygulama yalnızca derlendiği Mac'te çalışır. İmzalı ve onaylı `.dmg` üretimi: [`.github/RELEASING.md`](.github/RELEASING.md).

Yerel ağdaki `http://` sağlayıcılar (Ollama, LM Studio) çalışır; yerel olmayan düz `http://` adresleri macOS (ATS) tarafından engellenir, `https://` kullan.

## Mimari
Swift Package, tek sorumluluklu modüller (strict concurrency):

```
CleanerCore   Finding, Confidence, Impact (saf model)
DiskScanner   HomeScanner (tek geçişli ağaç), boyut hesabı, iptal bayrağı
Safety        SafetyGate (silmenin zorunlu geçidi)
Rules         Rule protokolü: ChildrenRule, FixedPathsRule, DevArtifactRule,
              InstallersRule, KnownApps, RuleEngine
DiskMonitor   Disk doluluk ölçümü, eşik, bildirim ve günlük LaunchAgent kaydı
RunningApps   Çalışan uygulamalar, bellek ölçümü, Kapat / Zorla kapat
Preferences   ProviderProfile, SettingsStore, SecretStore (Keychain)
AI            AIProvider (Anthropic / OpenAI uyumlu / Özel HTTP), AIPrompt, AIScorer
Cleaning      Cleaner (son kontrol + Çöp Kutusu), açık uygulama, kayıt ve geri alma
AppModel      ScanViewModel ve HomeFiles (@Observable, @MainActor)
CleanerApp    SwiftUI görünümleri (yalnızca arayüz)
TestSupport   TempDir, StubHTTP, StubTrasher
```
Tasarım belgesi: [`docs/superpowers/specs/`](docs/superpowers/specs), uygulama planı: [`docs/superpowers/plans/`](docs/superpowers/plans).

## Geliştirme
- Önce test (Swift Testing: `@Test`, `#expect`), sonra kod. Yeni kural = yeni `Rule` + fixture'lı birim testi.
- `AGENTS.md` / `CLAUDE.md` AI kod asistanları için proje kurallarını ve token tasarrufu yönergelerini içerir; `.claude/skills/` yeni kural ve yeni AI sağlayıcısı ekleme tarifleri sunar.
- Uygulama simgesi koddan üretilir (`scripts/make-icon.sh` → `Resources/AppIcon.icns`); tasarım değişmedikçe yeniden çalıştırmak gerekmez.
- Silme yalnızca `Safety` geçidinden geçer; bu kuralı bozan değişiklik kabul edilmez.

## Sınırlar ve yol haritası

**Bugünkü sınırlar**
- Disk uyarısı eşiği şimdilik sabit (%70); uygulama içinden ayarlanabilmesi sonraki sürümde.
- "Çalışan uygulamalar" çok süreçli uygulamalarda (ör. Chrome) yalnızca ana sürecin belleğini gösterir.
- Bir projeyi hiçbir dosyasını değiştirmeden yalnızca çalıştırmak iz bırakmaz; Breezy "kullanılmadı" değil, "değişmedi" der.
- Yalnızca **ev dizinini** tarar (harici diskler ve sistem alanı kapsam dışı).
- Toplu "AI ile iyileştir" tek istekte en büyük 40 belirsiz öğeyi değerlendirir.
- Otomatik güncelleme yok; yeni sürümü Releases sayfasından indirirsin.
- Uygulama arayüzü şimdilik Türkçe.

**Yol haritası** (öncelik sırasına göre, tamamlanınca işaretlenir)

*v2 — Manuel mod*
- [ ] Finder benzeri manuel gezgin: klasörleri boyutlarıyla gez, her öğede "AI'a sor".
- [ ] "Bu klasör gereksiz" diye işaretleyip saklama ve sonraki akıllı taramalara dahil etme.
- [x] Büyük dosya taramasında sonuçları klasör bittikçe akıtma.
- [ ] Kazanılan alan geçmişi (ne zaman, ne kadar temizlendi).

*v3 — Daha derin analiz*
- [ ] Docker/Podman: kullanılmayan imaj, kapsayıcı ve volume tespiti (kendi CLI'ları üzerinden).
- [ ] Öğrenme hafızası: senin "sakla/sil" kararlarından öğrenip önerileri kişiselleştirme (yalnızca yerelde).
- [ ] `Application Support` derin analizi (uygulama bazlı kalıntılar, kaldırılmış uygulamaların artıkları).
- [ ] Time Machine yerel anlık görüntüleri ve Mail ek önbelleği için bilgi kartları.

*Kalite ve sertleştirme*
- [ ] Kural taramalarını Swift eşzamanlılığına tam uyumlu hale getirme (`Rule` protokolünü `async` yapma).
- [x] Çöp Kutusu'na taşıma öncesi öğeyi yeniden doğrulama.
- [x] Projelerin son değişikliğine göre öneri; ek önbellek kuralları.
- [ ] İptal edilen taramanın hemen ardından yeniden taramaya izin verme.
- [ ] Toplu AI isteğini 40'tan fazla öğe için sıralı gruplara bölme.
- [ ] Harici disk ve başka birimleri tarama (isteğe bağlı, açık onayla).

*Dağıtım*
- [x] Developer ID imzası, notarization ve `.dmg`.
- [x] GitHub Actions ile test ve elle başlatılan yayın.
- [ ] Homebrew cask.
- [ ] İngilizce arayüz (yerelleştirme).

## SSS
**Dosyalarımı AI görüyor mu?** Hayır. Dosya içeriği hiçbir zaman okunmaz. AI açıksa yalnızca gizlenmiş yol, boyut ve yaş gider, ve her seferinde önce sen onaylarsın.

**AI olmadan çalışır mı?** Evet, tam çalışır. AI yalnızca ek yorum katar.

**Yanlışlıkla bir şey silersem?** Hiçbir şey kalıcı silinmez; Çöp Kutusu'ndan geri koyabilirsin.

**Alan neden hemen açılmadı?** Öğeler Çöp Kutusu'na taşınır; alan Çöp Kutusu'nu boşaltınca açılır (uygulama bunu hatırlatır ve "Çöp Kutusu'nu aç" düğmesi sunar).

**`node_modules`'u silersem proje bozulur mu?** Hayır, `npm install` ile geri gelir; internet gerekir ve eski sürüm yayından kalktıysa kurulamayabilir (uygulama bunu not düşer).

**Docker/OrbStack imajı büyük çıktı, silebilir miyim?** Bu dosyaları (`Docker.raw`, `data.img`) silmek yerine Docker/OrbStack'in kendi temizleme komutlarını kullan; uygulama bunları "geri gelmez" diye işaretler.

## Lisans
[MIT](LICENSE).
