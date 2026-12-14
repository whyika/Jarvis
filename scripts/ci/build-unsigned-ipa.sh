#!/usr/bin/env bash
# Сборка НЕПОДПИСАННОГО IPA (iPhone-приложение + встроенное приложение Apple Watch).
# Запускается на macOS-раннере GitHub Actions. Подпись делают Sideloadly/WatchBridge на Windows.
#
# Переменные окружения:
#   BUNDLE_ID_PREFIX  — bundle ID iPhone-приложения (обязательно), часы получат <prefix>.watchkitapp
#   BUILD_NUMBER      — CFBundleVersion (по умолчанию 1)
#   IPA_NAME          — имя файла (по умолчанию Jarvis-unsigned.ipa)
set -euo pipefail

: "${BUNDLE_ID_PREFIX:?Задайте BUNDLE_ID_PREFIX}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
IPA_NAME="${IPA_NAME:-Jarvis-unsigned.ipa}"

PROJECT="Jarvis.xcodeproj"
SCHEME="JarvisPhone"
DERIVED="build/DerivedData"
OUT="build/out"
LOGS="build/logs"
STAGE="build/ipa-stage"

mkdir -p "$OUT" "$LOGS"
rm -rf "$STAGE" "$LOGS/Build.xcresult"

beautify() {
  if command -v xcbeautify >/dev/null 2>&1; then
    if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
      xcbeautify --renderer github-actions
    else
      xcbeautify
    fi
  else
    cat
  fi
}

extract_errors() {
  local log="$1"
  grep -E "(^|[[:space:]])(error|fatal error):|\*\* BUILD FAILED \*\*|The following build commands failed" "$log" \
    | sed -E 's/^[[:space:]]+//' | awk '!seen[$0]++' | head -n 200 > "$LOGS/errors.txt" || true
  echo "---- Первые ошибки сборки (полный лог: $log) ----"
  head -n 40 "$LOGS/errors.txt" || true
}

echo "==> xcodebuild build (Release, generic iOS device, без подписи)"
echo "    BUNDLE_ID_PREFIX=$BUNDLE_ID_PREFIX BUILD_NUMBER=$BUILD_NUMBER"
set +e
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED" \
  -resultBundlePath "$LOGS/Build.xcresult" \
  BUNDLE_ID_PREFIX="$BUNDLE_ID_PREFIX" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="" \
  clean build 2>&1 | tee "$LOGS/xcodebuild-build.log" | beautify
status=${PIPESTATUS[0]}
set -e

if [[ $status -ne 0 ]]; then
  echo "::error title=xcodebuild::Сборка завершилась с кодом $status. См. артефакт build-logs (errors.txt, xcodebuild-build.log)."
  extract_errors "$LOGS/xcodebuild-build.log"
  exit "$status"
fi

APP="$DERIVED/Build/Products/Release-iphoneos/$SCHEME.app"
if [[ ! -d "$APP" ]]; then
  echo "::error::Не найден $APP"
  find "$DERIVED/Build/Products" -maxdepth 2 -name "*.app" -print || true
  exit 1
fi
if ! compgen -G "$APP/Watch/*.app" >/dev/null; then
  echo "::error::Приложение Apple Watch не встроено в $APP/Watch — WatchBridge такой IPA не примет"
  exit 1
fi

echo "==> Упаковка IPA"
mkdir -p "$STAGE/Payload"
# ditto сохраняет симлинки и права так же, как Xcode
ditto "$APP" "$STAGE/Payload/$(basename "$APP")"
# На всякий случай убираем следы подписи, если что-то подписалось ad-hoc.
find "$STAGE/Payload" -name "_CodeSignature" -type d -prune -exec rm -rf {} +
find "$STAGE/Payload" -name "embedded.mobileprovision" -delete
rm -f "$OUT/$IPA_NAME"
(cd "$STAGE" && zip -qry -X "../../$OUT/$IPA_NAME" Payload)
(cd "$OUT" && shasum -a 256 "$IPA_NAME" > "$IPA_NAME.sha256")

XCODE_VERSION="$(xcodebuild -version | tr '\n' ' ' | sed 's/ *$//')"
cat > "$OUT/build-info.json" <<JSON
{
  "ipa": "$IPA_NAME",
  "bundleIdPrefix": "$BUNDLE_ID_PREFIX",
  "watchBundleId": "$BUNDLE_ID_PREFIX.watchkitapp",
  "buildNumber": "$BUILD_NUMBER",
  "commit": "${GITHUB_SHA:-local}",
  "ref": "${GITHUB_REF_NAME:-local}",
  "runId": "${GITHUB_RUN_ID:-0}",
  "xcode": "$XCODE_VERSION",
  "builtAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
JSON

echo "==> Готово: $OUT/$IPA_NAME ($(du -h "$OUT/$IPA_NAME" | cut -f1))"
unzip -l "$OUT/$IPA_NAME" | grep -E "\.app/$|Info.plist$" | head -n 20 || true
