# Yayın

Yayın yalnızca elle başlar ve varsayılan olarak bir **taslak** üretir. Herkese açılması ayrı, bilinçli bir seçimdir.

1. `.github/release-notes/<sürüm>.md` dosyasını yaz ve değişikliği `main`'e al.
2. `test.yml` bu içerik için yeşil olmalı. Test edilen dal `main`'e aynı içerikle girdiyse yeniden koşmaz.
3. **Actions → Release → Run workflow**: dal `main`, sürüm örn. `1.0.0`.
4. **Releases** sayfasındaki taslaktan `Breezy.dmg` dosyasını indir ve Mac'inde dene.
   Denemeden yayınlamak için 3. adımda **Bütün denetimler geçerse yayınla** kutusunu işaretle: imza, Apple onayı, uygulamanın açılması ve yüklenen dosyanın aynı olması sınandıktan sonra sürüm kendiliğinden açılır.
5. Sorun yoksa taslakta **Publish release**. `v<sürüm>` etiketi o anda oluşur. Sorun varsa düzeltip aynı sürümle 3. adımı yinele, taslak yenisiyle değişir.

## Gerekli secret'lar (Settings → Secrets and variables → Actions)

| Ad | Değer |
|---|---|
| `CSC_LINK` | Developer ID Application sertifikasının `.p12` dosyası, base64 metin olarak |
| `CSC_KEY_PASSWORD` | `.p12` dışa aktarılırken verilen parola |
| `APPLE_ID` | Apple Developer hesabının e-postası |
| `APPLE_APP_SPECIFIC_PASSWORD` | account.apple.com'da oluşturulan uygulamaya özel parola |
| `APPLE_TEAM_ID` | developer.apple.com → Membership details'taki 10 karakterlik Team ID |

## Actions olmadan, Mac'te
```bash
xcrun notarytool store-credentials breezy   # bir kez
export SIGN_ID="Developer ID Application: Ad Soyad (TEAMID)" VERSION=1.0.0 BUILD=1
scripts/make-app.sh && NOTARY_PROFILE=breezy scripts/make-dmg.sh
```
