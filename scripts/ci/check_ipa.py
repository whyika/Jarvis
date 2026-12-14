#!/usr/bin/env python3
"""Проверка IPA на совместимость с бесплатным Apple ID (Personal Team), Sideloadly и WatchBridge.

Только стандартная библиотека Python 3.8+ — работает на macOS-раннере, Linux и Windows.

    python3 scripts/ci/check_ipa.py build/out/Jarvis-unsigned.ipa \
        --project-root . --report build/out/compat-report.md --json build/out/compat-report.json

Код выхода: 0 — нет ошибок (предупреждения допустимы), 1 — есть FAIL, 2 — файл не читается.
"""
from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import struct
import sys
import zipfile
from dataclasses import asdict, dataclass, field
from pathlib import Path, PurePosixPath

# Возможности, которые недоступны (или ненадёжны) для бесплатного аккаунта.
# Источник: таблица Apple "Supported capabilities" + известные ограничения Sideloadly/WatchBridge.
# Таблица Apple меняется — при сомнениях сверяйтесь с developer.apple.com/help/account/reference/supported-capabilities-ios
FORBIDDEN_ENTITLEMENTS = {
    "aps-environment": "Push Notifications",
    "com.apple.developer.aps-environment": "Push Notifications",
    "com.apple.developer.icloud-container-identifiers": "iCloud",
    "com.apple.developer.icloud-services": "iCloud",
    "com.apple.developer.ubiquity-kvstore-identifier": "iCloud key-value storage",
    "com.apple.developer.ubiquity-container-identifiers": "iCloud Documents",
    "com.apple.developer.associated-domains": "Associated Domains / Universal Links",
    "com.apple.developer.in-app-payments": "Apple Pay",
    "com.apple.developer.pass-type-identifiers": "Wallet",
    "com.apple.developer.networking.networkextension": "Network Extensions",
    "com.apple.developer.networking.vpn.api": "Personal VPN",
    "com.apple.developer.applesignin": "Sign in with Apple",
    "com.apple.developer.usernotifications.critical-alerts": "Critical Alerts",
    "com.apple.developer.devicecheck.appattest-environment": "App Attest",
    "com.apple.developer.weatherkit": "WeatherKit",
    "com.apple.developer.carplay-audio": "CarPlay",
}
RISKY_ENTITLEMENTS = {
    "com.apple.security.application-groups": "App Groups: WatchBridge предупреждает, что связь Watch App Group может быть пропущена; используйте WatchConnectivity",
    "com.apple.developer.healthkit": "HealthKit: проверьте на устройстве, доступность для Personal Team менялась",
    "com.apple.developer.siri": "SiriKit: может быть недоступен для Personal Team",
    "com.apple.developer.homekit": "HomeKit: проверьте на устройстве",
    "com.apple.developer.nfc.readersession.formats": "NFC: может быть недоступен для Personal Team",
    "keychain-access-groups": "Keychain Sharing: при переподписи группа меняется на ID команды",
}
PLACEHOLDER_PREFIXES = ("com.example", "io.github.example", "com.yourcompany", "org.example")
BUNDLE_ID_RE = re.compile(r"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$")
FREE_ACTIVE_APPS = 3      # одновременно установленных приложений (расширения/часы тоже считаются)
FREE_APP_IDS_PER_WEEK = 10

CPU_TYPES = {0x0100000C: "arm64", 0x0200000C: "arm64_32", 0x0000000C: "armv7", 0x01000007: "x86_64"}


@dataclass
class Check:
    status: str  # PASS | WARN | FAIL | INFO
    name: str
    detail: str


@dataclass
class Report:
    ipa: str
    checks: list = field(default_factory=list)
    bundles: list = field(default_factory=list)

    def add(self, status: str, name: str, detail: str) -> None:
        self.checks.append(Check(status, name, detail))

    @property
    def failed(self) -> bool:
        return any(c.status == "FAIL" for c in self.checks)


def read_plist(zf: zipfile.ZipFile, path: str) -> dict:
    with zf.open(path) as fh:
        return plistlib.load(fh)  # понимает и XML, и binary plist


def macho_archs(data: bytes) -> list:
    """Список архитектур из заголовка Mach-O (thin или fat)."""
    if len(data) < 8:
        return []
    magic_be = struct.unpack(">I", data[:4])[0]
    magic_le = struct.unpack("<I", data[:4])[0]
    if magic_be in (0xCAFEBABE, 0xCAFEBABF):  # fat
        count = struct.unpack(">I", data[4:8])[0]
        size = 20 if magic_be == 0xCAFEBABE else 32
        archs = []
        for i in range(min(count, 16)):
            off = 8 + i * size
            cpu = struct.unpack(">I", data[off:off + 4])[0]
            archs.append(CPU_TYPES.get(cpu, hex(cpu)))
        return archs
    if magic_le in (0xFEEDFACE, 0xFEEDFACF):
        cpu = struct.unpack("<I", data[4:8])[0]
        return [CPU_TYPES.get(cpu, hex(cpu))]
    return []


def scan_entitlement_files(root: Path) -> list:
    found = []
    if not root.is_dir():
        return found
    skip = {".git", "build", "DerivedData", "node_modules", ".build"}
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in skip and not d.endswith(".xcodeproj")]
        for name in filenames:
            if name.endswith((".entitlements", ".xcent")):
                p = Path(dirpath) / name
                try:
                    with open(p, "rb") as fh:
                        found.append((str(p.relative_to(root)), plistlib.load(fh)))
                except Exception as exc:  # noqa: BLE001
                    found.append((str(p.relative_to(root)), {"__error__": str(exc)}))
    return found


def check_entitlements(report: Report, source: str, ents: dict) -> None:
    if "__error__" in ents:
        report.add("WARN", "Entitlements", f"{source}: не читается ({ents['__error__']})")
        return
    for key in ents:
        if key in FORBIDDEN_ENTITLEMENTS:
            report.add("FAIL", "Возможность недоступна бесплатному Apple ID", f"{source}: {key} ({FORBIDDEN_ENTITLEMENTS[key]})")
        elif key in RISKY_ENTITLEMENTS:
            report.add("WARN", "Рискованная возможность", f"{source}: {RISKY_ENTITLEMENTS[key]}")
        elif key.startswith("com.apple.developer."):
            report.add("WARN", "Неизвестная возможность", f"{source}: {key} — проверьте доступность для Personal Team")


def analyse(ipa: Path, project_root: Path | None, require_watch: bool) -> Report:
    report = Report(ipa=str(ipa))
    try:
        zf = zipfile.ZipFile(ipa)
    except (zipfile.BadZipFile, FileNotFoundError) as exc:
        report.add("FAIL", "Архив IPA", f"Не открывается: {exc}")
        return report

    with zf:
        names = zf.namelist()
        bad = zf.testzip()
        if bad:
            report.add("FAIL", "Целостность ZIP", f"Повреждён файл {bad}")
        size_mb = ipa.stat().st_size / 1024 / 1024
        report.add("INFO", "Размер IPA", f"{size_mb:.2f} МБ, файлов: {len(names)}")

        apps = sorted({PurePosixPath(*PurePosixPath(n).parts[:2]).as_posix() for n in names
                       if n.startswith("Payload/") and len(PurePosixPath(n).parts) >= 2
                       and PurePosixPath(n).parts[1].endswith(".app")})
        if len(apps) != 1:
            report.add("FAIL", "Структура Payload", f"Ожидалось ровно одно Payload/*.app, найдено: {apps or 'ничего'}")
            return report
        phone_app = apps[0]
        report.add("PASS", "Структура Payload", phone_app)

        # Все вложенные бандлы (часы, расширения) — каждому нужен свой App ID.
        bundle_dirs = {phone_app}
        for n in names:
            m = re.match(rf"^({re.escape(phone_app)}/(?:Watch|PlugIns|Extensions|AppClips)/[^/]+\.(?:app|appex))/", n)
            if m:
                bundle_dirs.add(m.group(1))
            m2 = re.match(rf"^({re.escape(phone_app)}/Watch/[^/]+\.app/(?:PlugIns|Extensions)/[^/]+\.appex)/", n)
            if m2:
                bundle_dirs.add(m2.group(1))

        infos = {}
        for bdir in sorted(bundle_dirs):
            plist_path = f"{bdir}/Info.plist"
            if plist_path not in names:
                report.add("FAIL", "Info.plist", f"Нет {plist_path}")
                continue
            try:
                info = read_plist(zf, plist_path)
            except Exception as exc:  # noqa: BLE001
                report.add("FAIL", "Info.plist", f"{plist_path} не читается: {exc}")
                continue
            infos[bdir] = info
            bid = info.get("CFBundleIdentifier", "")
            exe = info.get("CFBundleExecutable", "")
            entry = {
                "path": bdir,
                "bundleId": bid,
                "version": f"{info.get('CFBundleShortVersionString', '?')} ({info.get('CFBundleVersion', '?')})",
                "minOS": info.get("MinimumOSVersion", "?"),
                "platform": ",".join(info.get("CFBundleSupportedPlatforms", [])) or "?",
                "archs": [],
            }
            if not BUNDLE_ID_RE.match(bid or ""):
                report.add("FAIL", "Bundle ID", f"{bdir}: некорректный CFBundleIdentifier '{bid}' (только латиница, цифры, '-' и '.')")
            if "$(" in bid:
                report.add("FAIL", "Bundle ID", f"{bdir}: неразвёрнутая переменная в '{bid}'")
            exe_path = f"{bdir}/{exe}"
            if not exe or exe_path not in names:
                report.add("FAIL", "Исполняемый файл", f"{bdir}: нет {exe_path}")
            else:
                with zf.open(exe_path) as fh:
                    head = fh.read(4096)
                entry["archs"] = macho_archs(head)
                if not entry["archs"]:
                    report.add("FAIL", "Исполняемый файл", f"{exe_path}: не Mach-O")
                elif not set(entry["archs"]) & {"arm64", "arm64_32"}:
                    report.add("FAIL", "Архитектура", f"{exe_path}: {entry['archs']} — нет arm64/arm64_32 (это сборка для симулятора?)")
            if any(n.startswith(f"{bdir}/_CodeSignature/") for n in names):
                report.add("INFO", "Подпись", f"{bdir}: есть _CodeSignature — будет заменена при переподписи")
            if f"{bdir}/embedded.mobileprovision" in names:
                report.add("INFO", "Профиль", f"{bdir}: есть embedded.mobileprovision — будет заменён")
            for n in names:
                if n.startswith(f"{bdir}/") and n.endswith((".xcent", ".entitlements")) and n.count("/") == bdir.count("/") + 1:
                    try:
                        check_entitlements(report, n, read_plist(zf, n))
                    except Exception:  # noqa: BLE001
                        pass
            report.bundles.append(entry)

        phone = infos.get(phone_app, {})
        phone_id = phone.get("CFBundleIdentifier", "")
        if phone_id:
            report.add("PASS", "Bundle ID iPhone", f"{phone_id}, minOS {phone.get('MinimumOSVersion', '?')}")
            if phone_id.lower().startswith(PLACEHOLDER_PREFIXES):
                report.add("WARN", "Bundle ID iPhone",
                           f"'{phone_id}' похож на шаблонный — бесплатный Apple ID может не зарегистрировать занятый ID. "
                           "Задайте свой BUNDLE_ID_PREFIX (переменная репозитория или параметр запуска).")
        if "UIRequiredDeviceCapabilities" in phone:
            report.add("INFO", "Требования к устройству", str(phone["UIRequiredDeviceCapabilities"]))

        watch_apps = sorted(b for b in infos if b.startswith(f"{phone_app}/Watch/") and b.endswith(".app"))
        if not watch_apps:
            report.add("FAIL" if require_watch else "WARN", "Приложение Apple Watch",
                       f"Нет {phone_app}/Watch/*.app — WatchBridge требует IPA с iPhone- и Watch-приложением")
        elif len(watch_apps) > 1:
            report.add("FAIL", "Приложение Apple Watch", f"Найдено несколько: {watch_apps}")
        else:
            w = infos[watch_apps[0]]
            wid = w.get("CFBundleIdentifier", "")
            report.add("PASS", "Приложение Apple Watch", f"{watch_apps[0]} ({wid}), minOS {w.get('MinimumOSVersion', '?')}")
            if not (w.get("WKApplication") is True or w.get("WKWatchKitApp") is True):
                report.add("FAIL", "Watch Info.plist", "Нет WKApplication=YES (single-target watch app)")
            companion = w.get("WKCompanionAppBundleIdentifier")
            if companion != phone_id:
                report.add("FAIL", "WKCompanionAppBundleIdentifier",
                           f"'{companion}' не совпадает с bundle ID iPhone '{phone_id}' — часы не свяжутся с телефоном")
            else:
                report.add("PASS", "WKCompanionAppBundleIdentifier", f"совпадает с {phone_id}")
            if not wid.startswith(phone_id + "."):
                report.add("FAIL", "Bundle ID часов", f"'{wid}' должен начинаться с '{phone_id}.'")
            platforms = w.get("CFBundleSupportedPlatforms", [])
            if platforms and "WatchOS" not in platforms:
                report.add("FAIL", "Платформа часов", f"CFBundleSupportedPlatforms={platforms} (ожидается WatchOS, не симулятор)")

        n_ids = len(report.bundles)
        if n_ids > FREE_APP_IDS_PER_WEEK:
            report.add("FAIL", "Лимит App ID", f"{n_ids} бандлов > {FREE_APP_IDS_PER_WEEK} App ID в неделю для бесплатного аккаунта")
        elif n_ids > FREE_ACTIVE_APPS:
            report.add("WARN", "Лимит приложений", f"{n_ids} бандлов: бесплатный аккаунт держит {FREE_ACTIVE_APPS} активных приложения, вложенные бандлы тоже считаются")
        else:
            report.add("PASS", "Лимиты бесплатного Apple ID",
                       f"{n_ids} App ID из {FREE_APP_IDS_PER_WEEK}/неделю; займёт {n_ids} из {FREE_ACTIVE_APPS} слотов активных приложений; срок жизни подписи — 7 дней")

    if project_root is not None:
        files = scan_entitlement_files(project_root)
        if not files:
            report.add("PASS", "Entitlements проекта", "Нет .entitlements — используются только возможности, доступные любому Apple ID")
        for source, ents in files:
            check_entitlements(report, source, ents)
            if not any(c.detail.startswith(source) for c in report.checks if c.status in ("FAIL", "WARN")):
                report.add("PASS", "Entitlements", f"{source}: OK")

    if not any(c.status == "FAIL" for c in report.checks):
        report.add("PASS", "Итог", "IPA подходит для Sideloadly (iPhone) и WatchBridge (iPhone + Watch) с бесплатным Apple ID")
    return report


ICONS = {"PASS": "✅", "WARN": "⚠️", "FAIL": "❌", "INFO": "ℹ️"}


def to_markdown(report: Report) -> str:
    lines = [f"## Проверка совместимости: `{os.path.basename(report.ipa)}`", "",
             "| | Проверка | Результат |", "|---|---|---|"]
    for c in report.checks:
        detail = c.detail.replace("|", "\\|")
        lines.append(f"| {ICONS.get(c.status, '')} {c.status} | {c.name} | {detail} |")
    if report.bundles:
        lines += ["", "### Бандлы", "", "| Путь | Bundle ID | Версия | minOS | Архитектуры |", "|---|---|---|---|---|"]
        for b in report.bundles:
            lines.append(f"| `{b['path']}` | `{b['bundleId']}` | {b['version']} | {b['minOS']} | {', '.join(b['archs'])} |")
    return "\n".join(lines) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("ipa", type=Path)
    ap.add_argument("--project-root", type=Path, help="папка проекта для поиска .entitlements")
    ap.add_argument("--report", type=Path, help="записать отчёт Markdown")
    ap.add_argument("--json", type=Path, help="записать отчёт JSON")
    ap.add_argument("--allow-no-watch", action="store_true", help="не считать ошибкой отсутствие Watch-приложения")
    args = ap.parse_args()

    if not args.ipa.is_file():
        print(f"Файл не найден: {args.ipa}", file=sys.stderr)
        return 2

    report = analyse(args.ipa, args.project_root, require_watch=not args.allow_no_watch)
    md = to_markdown(report)
    print(md)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(md, encoding="utf-8")
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps({"ipa": report.ipa, "ok": not report.failed,
                                         "checks": [asdict(c) for c in report.checks],
                                         "bundles": report.bundles}, ensure_ascii=False, indent=2), encoding="utf-8")
    if os.environ.get("GITHUB_ACTIONS") == "true":
        for c in report.checks:
            if c.status in ("FAIL", "WARN"):
                level = "error" if c.status == "FAIL" else "warning"
                print(f"::{level} title={c.name}::{c.detail}")
    return 1 if report.failed else 0


if __name__ == "__main__":
    sys.exit(main())
