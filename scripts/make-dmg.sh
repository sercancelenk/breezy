#!/bin/bash
# build/Breezy.app paketinden imzalı, Apple onaylı (notarized + stapled) build/Breezy.dmg üretir.
# Önce: SIGN_ID="Developer ID Application: …" scripts/make-app.sh
# Notarization kimliği iki yoldan biriyle verilir:
#   NOTARY_PROFILE  (Mac'te: xcrun notarytool store-credentials <profil>)
#   APPLE_ID + APPLE_APP_SPECIFIC_PASSWORD + APPLE_TEAM_ID  (GitHub Actions)
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/Breezy.app"
DMG="build/Breezy.dmg"
SIGN_ID="${SIGN_ID:?SIGN_ID gerekli (Developer ID Application)}"

fail() { echo "HATA: $*" >&2; exit 1; }

if [ -n "${NOTARY_PROFILE:-}" ]; then
  NOTARY=(--keychain-profile "$NOTARY_PROFILE")
else
  NOTARY=(--apple-id "${APPLE_ID:?}" --password "${APPLE_APP_SPECIFIC_PASSWORD:?}" --team-id "${APPLE_TEAM_ID:?}")
fi

echo "== Paket denetimi"
[ -d "$APP" ] || fail "$APP yok, önce scripts/make-app.sh çalıştır"
codesign --verify --strict --verbose=2 "$APP"
INFO="$(codesign --display --verbose=4 "$APP" 2>&1)"
for want in "Authority=Developer ID Application" "Timestamp=" "TeamIdentifier="; do
  [[ "$INFO" == *"$want"* ]] || fail "imzada '$want' yok (ad-hoc imzalı paket dağıtılamaz)"
done
[[ "$INFO" =~ flags=[^[:space:]]*runtime ]] || fail "hardened runtime kapalı"
ENTITLEMENTS="$(codesign --display --entitlements - --xml "$APP" 2>/dev/null)"
[[ "$ENTITLEMENTS" != *get-task-allow* ]] || fail "get-task-allow açık, Apple reddeder"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/CleanerApp")"
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || fail "evrensel değil: $ARCHS"
grep -q "Library/LaunchAgents/com.sercancelenk.breezy.diskcheck.plist" "$APP/Contents/_CodeSignature/CodeResources" \
  || fail "LaunchAgent imzanın kapsamında değil"
# Kararlı gereksinim (bundle id + ekip): izinlerin ve Keychain erişiminin güncellemede korunması buna bağlı.
codesign --display --requirements - "$APP" 2>&1

echo "== Disk imajı"
WORK="$(mktemp -d)"
MOUNT="$WORK/mnt"
cleanup() {
  hdiutil detach "$MOUNT" -quiet 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT
mkdir "$WORK/dmg"
ditto "$APP" "$WORK/dmg/Breezy.app"
ln -s /Applications "$WORK/dmg/Applications"
rm -f "$DMG" "$DMG.sha256"
# CI makinelerinde hdiutil arada "Resource busy" verir; yalnızca bu adım en çok üç kez denenir.
for attempt in 1 2 3; do
  hdiutil create -quiet -ov -volname "Breezy" -srcfolder "$WORK/dmg" -format UDZO "$DMG" && break
  [ "$attempt" -lt 3 ] || fail "disk imajı oluşturulamadı"
  sleep 5
done
codesign --sign "$SIGN_ID" --timestamp --identifier com.sercancelenk.breezy.dmg "$DMG"

echo "== Apple onayı (birkaç dakika sürebilir)"
RESULT="$(xcrun notarytool submit "$DMG" "${NOTARY[@]}" --wait --timeout 30m --output-format json)" || true
STATUS="$(plutil -extract status raw -o - - <<<"$RESULT" 2>/dev/null)" || STATUS="yanıt okunamadı"
if [ "$STATUS" != "Accepted" ]; then
  echo "$RESULT" >&2
  if ID="$(plutil -extract id raw -o - - <<<"$RESULT" 2>/dev/null)"; then
    xcrun notarytool log "$ID" "${NOTARY[@]}" >&2 || true
  fi
  fail "Apple onaylamadı: $STATUS"
fi
xcrun stapler staple "$DMG"

echo "== Son denetim"
xcrun stapler validate "$DMG"
codesign --verify --strict --verbose=2 "$DMG"
mkdir "$MOUNT"
hdiutil attach "$DMG" -quiet -readonly -nobrowse -mountpoint "$MOUNT"
# Kullanıcının kopyalayacağı uygulamanın kendisi de onaylı olmalı.
codesign --verify --strict --check-notarization -R="notarized" --verbose=2 "$MOUNT/Breezy.app"
hdiutil detach "$MOUNT" -quiet
(cd build && shasum -a 256 Breezy.dmg > Breezy.dmg.sha256)
cat "$DMG.sha256"
