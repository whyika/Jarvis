#!/usr/bin/env bash
# Юнит-тесты общей логики (счётчик, слияние состояний, сохранение) на iOS Simulator.
set -euo pipefail

PROJECT="Jarvis.xcodeproj"
SCHEME="JarvisCoreTests"
LOGS="build/logs"
mkdir -p "$LOGS"
rm -rf "$LOGS/Tests.xcresult"

# Самый новый доступный симулятор iPhone (имена моделей меняются от образа к образу).
DEVICE_ID="$(xcrun simctl list devices available -j | python3 -c '
import json, sys, re
data = json.load(sys.stdin)["devices"]
def ver(runtime):
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
best = None
for runtime, devices in data.items():
    if "iOS" not in runtime:
        continue
    for d in devices:
        if d.get("isAvailable") and d["name"].startswith("iPhone"):
            key = ver(runtime)
            if best is None or key > best[0]:
                best = (key, d["udid"], d["name"], runtime)
if not best:
    sys.exit("Нет доступных симуляторов iPhone")
print(best[1])
print(f"Симулятор: {best[2]} ({best[3]})", file=sys.stderr)
')"

beautify() {
  if command -v xcbeautify >/dev/null 2>&1; then
    if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then xcbeautify --renderer github-actions; else xcbeautify; fi
  else
    cat
  fi
}

set +e
xcodebuild test \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination "id=$DEVICE_ID" \
  -derivedDataPath build/DerivedDataTests \
  -resultBundlePath "$LOGS/Tests.xcresult" \
  CODE_SIGNING_ALLOWED=NO \
  2>&1 | tee "$LOGS/xcodebuild-test.log" | beautify
status=${PIPESTATUS[0]}
set -e

if [[ $status -ne 0 ]]; then
  grep -E "error:|failed|XCTAssert" "$LOGS/xcodebuild-test.log" | awk '!seen[$0]++' | head -n 100 > "$LOGS/test-errors.txt" || true
  echo "::error title=Unit tests::Тесты не прошли (код $status). См. артефакт build-logs → test-errors.txt / Tests.xcresult"
  exit "$status"
fi
echo "==> Тесты пройдены"
