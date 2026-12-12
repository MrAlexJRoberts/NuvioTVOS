#!/usr/bin/env python3
"""Check an unsigned sideload IPA before anyone installs or publishes it.

Reads the IPA directly (Info.plist files, Mach-O headers and the entitlements in
each executable's code signature), so it runs the same on macOS and Linux and
needs no Xcode tools. Exits 1 on any error; warnings are reported but pass.

    python3 -I scripts/validate_ipa.py build-ipa/NuvioTV-unsigned.ipa \
        --entitlements tvosApp/TopShelf/TopShelf.entitlements \
        --report build-ipa/validation.json

Checks:
  - one Payload/*.app; tvOS platform keys (DTPlatformName, CFBundleSupportedPlatforms,
    UIDeviceFamily 3) and a MinimumOSVersion
  - the app's bundle identifier (--bundle-id), and a Top Shelf extension
    (com.apple.tv-top-shelf) whose identifier is the app's plus ".TopShelf" and
    whose versions match the app's
  - every Mach-O in the app: an arm64 slice built for tvOS (not the simulator),
    with a minimum tvOS no newer than the app's
  - the app and the Top Shelf executables both carry exactly the App Group from
    --entitlements, which sideloaders (atvloadly's Impactor, AltStore, SideStore)
    read when they re-sign; without it the Top Shelf stays empty
  - the app's strings: Languages/index.json and one table per language it lists,
    written by the "Generate Language Tables" build phase (--no-language-tables skips)
"""

from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import re
import posixpath
import struct
import sys
import subprocess
import tempfile
from pathlib import Path
import zipfile
from dataclasses import dataclass, field

APP_GROUPS_KEY = "com.apple.security.application-groups"
TOP_SHELF_POINT = "com.apple.tv-top-shelf"

FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC = 0xFEEDFACE
CPU_TYPE_ARM64 = 0x0100000C
LC_CODE_SIGNATURE = 0x1D
LC_VERSION_MIN_TVOS = 0x2F
LC_BUILD_VERSION = 0x32
PLATFORM_TVOS = 3
PLATFORM_TVOS_SIMULATOR = 8
PLATFORM_NAMES = {1: "macOS", 2: "iOS", 3: "tvOS", 4: "watchOS", 6: "Mac Catalyst",
                  7: "iOS Simulator", 8: "tvOS Simulator", 9: "watchOS Simulator",
                  11: "visionOS", 12: "visionOS Simulator"}
CPU_NAMES = {CPU_TYPE_ARM64: "arm64", 0x01000007: "x86_64", 12: "arm", 7: "i386"}
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_EMBEDDED_ENTITLEMENTS = 0xFADE7171
CSSLOT_ENTITLEMENTS = 5


# The official upstream IPA observed to work on the target Apple TV.
REFERENCE_SHA256 = "58062a9db13dbb1270f335dcec0a69e0fcb2c161f7dbfa659aa8b2e42dbdde09"
REFERENCE_APP = "Payload/NuvioTV.app"
REFERENCE_FRAMEWORKS = frozenset(
    f"Frameworks/{name}.framework/{name}" for name in (
        'Libass',
        'Libavcodec',
        'Libavdevice',
        'Libavfilter',
        'Libavformat',
        'Libavutil',
        'Libbluray',
        'Libcrypto',
        'Libdav1d',
        'Libdovi',
        'Libfreetype',
        'Libfribidi',
        'Libharfbuzz',
        'Libmpv',
        'Libplacebo',
        'Libshaderc_combined',
        'Libssl',
        'Libswresample',
        'Libswscale',
        'Libuavs3d',
        'Libuchardet',
        'Libunibreak',
        'gmp',
        'gnutls',
        'hogweed',
        'lcms2',
        'nettle',
    )
)


@dataclass
class Slice:
    cpu: str
    cpu_subtype: int
    platform: int | None = None
    minos: str | None = None
    entitlements: dict | None = None
    signed: bool = False


@dataclass
class Report:
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)
    facts: dict = field(default_factory=dict)

    def error(self, message: str) -> None:
        self.errors.append(message)

    def warn(self, message: str) -> None:
        self.warnings.append(message)


def version_tuple(text: str) -> tuple[int, ...]:
    parts = []
    for piece in str(text).split("."):
        digits = "".join(ch for ch in piece if ch.isdigit())
        parts.append(int(digits) if digits else 0)
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts[:3])


def decode_version(value: int) -> str:
    return f"{value >> 16}.{(value >> 8) & 0xFF}.{value & 0xFF}"


def is_macho(data: bytes) -> bool:
    if len(data) < 8:
        return False
    big = struct.unpack(">I", data[:4])[0]
    little = struct.unpack("<I", data[:4])[0]
    if big in (FAT_MAGIC, FAT_MAGIC_64):
        # Java class files share 0xCAFEBABE; their next word is a version, not a small count.
        return 0 < struct.unpack(">I", data[4:8])[0] < 32
    return little in (MH_MAGIC_64, MH_MAGIC)


def parse_entitlements(data: bytes, slice_start: int, dataoff: int, datasize: int) -> tuple[dict | None, bool]:
    start = slice_start + dataoff
    blob = data[start:start + datasize]
    if len(blob) < 12:
        return None, False
    magic, _length, count = struct.unpack(">III", blob[:12])
    if magic != CSMAGIC_EMBEDDED_SIGNATURE:
        return None, False
    for index in range(count):
        entry = 12 + index * 8
        slot, offset = struct.unpack(">II", blob[entry:entry + 8])
        if slot != CSSLOT_ENTITLEMENTS:
            continue
        blob_magic, blob_length = struct.unpack(">II", blob[offset:offset + 8])
        if blob_magic != CSMAGIC_EMBEDDED_ENTITLEMENTS:
            continue
        xml = blob[offset + 8:offset + blob_length]
        try:
            value = plistlib.loads(xml)
        except Exception:  # noqa: BLE001 - reported as unreadable below
            return {"__unreadable__": True}, True
        return value if isinstance(value, dict) else {}, True
    return {}, True


def parse_thin(data: bytes, start: int, cpu: int, subtype: int) -> Slice:
    result = Slice(cpu=CPU_NAMES.get(cpu, hex(cpu)), cpu_subtype=subtype)
    magic = struct.unpack("<I", data[start:start + 4])[0]
    header_size = 32 if magic == MH_MAGIC_64 else 28
    if magic not in (MH_MAGIC_64, MH_MAGIC):
        return result
    _, cputype, cpusubtype, _filetype, ncmds, _sizeofcmds, _flags = struct.unpack(
        "<IiiIIII", data[start:start + 28])
    result.cpu = CPU_NAMES.get(cputype, hex(cputype))
    result.cpu_subtype = cpusubtype & 0xFFFFFF
    offset = start + header_size
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack("<II", data[offset:offset + 8])
        if cmdsize < 8:
            break
        if cmd == LC_BUILD_VERSION:
            platform, minos = struct.unpack("<II", data[offset + 8:offset + 16])
            result.platform, result.minos = platform, decode_version(minos)
        elif cmd == LC_VERSION_MIN_TVOS and result.platform is None:
            (version,) = struct.unpack("<I", data[offset + 8:offset + 12])
            result.platform, result.minos = PLATFORM_TVOS, decode_version(version)
        elif cmd == LC_CODE_SIGNATURE:
            dataoff, datasize = struct.unpack("<II", data[offset + 8:offset + 16])
            result.entitlements, result.signed = parse_entitlements(data, start, dataoff, datasize)
        offset += cmdsize
    return result


def parse_macho(data: bytes) -> list[Slice]:
    big = struct.unpack(">I", data[:4])[0]
    if big in (FAT_MAGIC, FAT_MAGIC_64):
        (count,) = struct.unpack(">I", data[4:8])
        slices = []
        entry_size = 32 if big == FAT_MAGIC_64 else 20
        for index in range(count):
            entry = 8 + index * entry_size
            if big == FAT_MAGIC_64:
                cpu, subtype, offset, _size, _align, _ = struct.unpack(">iiQQII", data[entry:entry + 32])
            else:
                cpu, subtype, offset, _size, _align = struct.unpack(">iiIII", data[entry:entry + 20])
            slices.append(parse_thin(data, offset, cpu, subtype))
        return slices
    return [parse_thin(data, 0, 0, 0)]


def load_plist(archive: zipfile.ZipFile, path: str) -> dict:
    try:
        value = plistlib.loads(archive.read(path))
    except KeyError:
        return {}
    return value if isinstance(value, dict) else {}


def arm64_slice(slices: list[Slice]) -> Slice | None:
    return next((s for s in slices if s.cpu == "arm64"), None)


def check_bundle_binary(archive: zipfile.ZipFile, bundle: str, info: dict, label: str,
                        report: Report) -> Slice | None:
    executable = info.get("CFBundleExecutable")
    if not executable:
        report.error(f"{label}: Info.plist has no CFBundleExecutable")
        return None
    path = f"{bundle}/{executable}"
    try:
        data = archive.read(path)
    except KeyError:
        report.error(f"{label}: executable {executable} is missing")
        return None
    if not is_macho(data):
        report.error(f"{label}: {executable} is not a Mach-O file")
        return None
    return arm64_slice(parse_macho(data))


def language_table_name(tag: str) -> str:
    """As generate_language_tables.py and L10nCatalogStore name a language's table."""
    return "lang-" + re.sub(r"[^A-Za-z0-9-]", "_", tag) + ".json"


def check_language_tables(archive: zipfile.ZipFile, app: str, names: list[str], report: Report) -> None:
    index_path = f"{app}/Languages/index.json"
    if index_path not in names:
        report.error("no Languages/index.json: the \"Generate Language Tables\" build phase didn't run, "
                     "so the app would show only its English fallbacks")
        return
    try:
        tags = json.loads(archive.read(index_path))
    except ValueError:
        report.error("Languages/index.json is not valid JSON")
        return
    if not isinstance(tags, list) or not all(isinstance(t, str) for t in tags):
        report.error("Languages/index.json is not a list of language tags")
        return
    missing = [t for t in tags if f"{app}/Languages/{language_table_name(t)}" not in names]
    if missing:
        report.error(f"Languages/ lacks tables for {', '.join(missing)}")
    if "en" not in tags:
        report.error("Languages/index.json doesn't list English (en)")
    report.facts["languages"] = len(tags)
    if any(n.endswith("/AppLanguageCatalog.json") for n in names if n.startswith(app + "/")):
        report.warn("the whole AppLanguageCatalog.json is in the app as well; only the tables are needed")


def file_sha256(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_reference(path: str) -> dict[str, bytes]:
    """Only trust the exact upstream artifact, not an arbitrary supplied baseline."""
    if file_sha256(path) != REFERENCE_SHA256:
        raise ValueError("reference IPA SHA-256 differs from the pinned official release")
    with zipfile.ZipFile(path) as archive:
        result = {}
        for relative in sorted(REFERENCE_FRAMEWORKS):
            name = f"{REFERENCE_APP}/{relative}"
            if archive.namelist().count(name) != 1:
                raise ValueError(f"reference IPA must contain exactly one {relative}")
            data = archive.read(name)
            arm = arm64_slice(parse_macho(data))
            if not arm or arm.platform != PLATFORM_TVOS or arm.minos != "100.0.0":
                raise ValueError(f"unexpected reference framework metadata: {relative}")
            result[relative] = data
        return result


def unsigned_bytes(data: bytes) -> bytes:
    """Use Apple's signature-removal tool on a temporary COPY, never the IPA."""
    if not any(s.signed for s in parse_macho(data)):
        return data
    if sys.platform != "darwin":
        raise ValueError("signature-only comparison requires macOS codesign")
    with tempfile.TemporaryDirectory(prefix="nuvio-compare-") as folder:
        target = Path(folder) / "framework"
        target.write_bytes(data)
        target.chmod(0o700)
        subprocess.run(["/usr/bin/codesign", "--remove-signature", str(target)],
                       check=True, capture_output=True)
        stripped = target.read_bytes()
        if any(s.signed for s in parse_macho(stripped)):
            raise ValueError("codesign did not remove the signature")
        return stripped


def compare_reference(data: bytes, reference: bytes) -> dict:
    """Full-file equality, or full-file equality after Apple removes signatures."""
    candidate_hash = hashlib.sha256(data).hexdigest()
    reference_hash = hashlib.sha256(reference).hexdigest()
    result = {"candidate_sha256": candidate_hash, "reference_sha256": reference_hash,
              "match": False, "method": "different"}
    if data == reference:
        return {**result, "match": True, "method": "exact"}
    try:
        left, right = unsigned_bytes(data), unsigned_bytes(reference)
    except (OSError, ValueError, subprocess.CalledProcessError, struct.error) as exc:
        return {**result, "detail": str(exc)}
    result.update(candidate_unsigned_sha256=hashlib.sha256(left).hexdigest(),
                  reference_unsigned_sha256=hashlib.sha256(right).hexdigest())
    if left == right:
        result.update(match=True, method="exact-after-signature-removal")
    return result


def validate(ipa_path: str, bundle_id: str, expected_groups: list[str], language_tables: bool = True,
             reference_ipa: str | None = None) -> Report:
    report = Report()
    report.facts["sha256"] = file_sha256(ipa_path)
    reference = {}
    comparisons = {}
    if reference_ipa is not None:
        try:
            reference = load_reference(reference_ipa)
        except (OSError, ValueError, KeyError, zipfile.BadZipFile, struct.error) as exc:
            report.error(f"invalid official reference IPA: {exc}")
            return report
        report.facts["reference_ipa_sha256"] = REFERENCE_SHA256
        report.facts["reference_framework_comparisons"] = comparisons

    with zipfile.ZipFile(ipa_path) as archive:
        names = archive.namelist()
        if len(names) != len(set(names)):
            report.error("IPA contains duplicate ZIP entries")
            return report
        apps = sorted({n.split("/")[1] for n in names
                       if n.startswith("Payload/") and n.count("/") >= 2 and n.split("/")[1].endswith(".app")})
        if len(apps) != 1:
            report.error(f"expected one Payload/*.app, found {apps or 'none'}")
            return report
        app = f"Payload/{apps[0]}"
        info = load_plist(archive, f"{app}/Info.plist")
        if not info:
            report.error("the app has no readable Info.plist")
            return report

        facts = report.facts
        facts.update({
            "app": apps[0],
            "bundle_id": info.get("CFBundleIdentifier"),
            "version": info.get("CFBundleShortVersionString"),
            "build": info.get("CFBundleVersion"),
            "minimum_tvos": info.get("MinimumOSVersion"),
            "platform": info.get("DTPlatformName"),
            "sdk": info.get("DTSDKName"),
            "xcode": info.get("DTXcode"),
        })
        if info.get("CFBundleIdentifier") != bundle_id:
            report.error(f"bundle identifier is {info.get('CFBundleIdentifier')!r}, expected {bundle_id!r}")
        if info.get("DTPlatformName") != "appletvos":
            report.error(f"DTPlatformName is {info.get('DTPlatformName')!r}, expected 'appletvos' (a device build)")
        if "AppleTVOS" not in (info.get("CFBundleSupportedPlatforms") or []):
            report.error("CFBundleSupportedPlatforms does not list AppleTVOS")
        if 3 not in (info.get("UIDeviceFamily") or []):
            report.error("UIDeviceFamily does not include 3 (Apple TV)")
        minimum = info.get("MinimumOSVersion")
        if not minimum:
            report.error("Info.plist has no MinimumOSVersion")
        if any(n.startswith(f"{app}/embedded.mobileprovision") for n in names):
            report.warn("the app carries embedded.mobileprovision; an unsigned build should not")
        if language_tables:
            check_language_tables(archive, app, names, report)

        # Top Shelf extension, found by extension point as the app does.
        appexes = sorted({"/".join(n.split("/")[:4]) for n in names
                          if n.startswith(f"{app}/PlugIns/") and n.split("/")[3].endswith(".appex")})
        top_shelf = None
        for appex in appexes:
            appex_info = load_plist(archive, f"{appex}/Info.plist")
            point = (appex_info.get("NSExtension") or {}).get("NSExtensionPointIdentifier")
            if point == TOP_SHELF_POINT:
                top_shelf = (appex, appex_info)
                break
        facts["extensions"] = [posixpath.basename(a) for a in appexes]
        if top_shelf is None:
            report.error("no Top Shelf extension (com.apple.tv-top-shelf) in PlugIns")
        else:
            appex, appex_info = top_shelf
            expected_appex_id = f"{bundle_id}.TopShelf"
            if appex_info.get("CFBundleIdentifier") != expected_appex_id:
                report.error(f"Top Shelf identifier is {appex_info.get('CFBundleIdentifier')!r}, "
                             f"expected {expected_appex_id!r}")
            for key in ("CFBundleShortVersionString", "CFBundleVersion"):
                if appex_info.get(key) != info.get(key):
                    report.error(f"Top Shelf {key} {appex_info.get(key)!r} differs from the app's {info.get(key)!r}")

        # Reference comparison is required for every pinned framework when enabled,
        # even if a candidate changes its minimum OS metadata to a lower version.
        if reference:
            for relative, original in reference.items():
                try:
                    candidate = archive.read(f"{app}/{relative}")
                except KeyError:
                    report.error(f"{relative}: missing pinned reference framework")
                    continue
                comparison = compare_reference(candidate, original)
                comparisons[relative] = comparison
                if not comparison["match"]:
                    report.error(f"{relative}: differs from the pinned official framework binary")

        # Every Mach-O: arm64, tvOS device, minimum OS no newer than the app's.
        checked = 0
        for name in names:
            if not name.startswith(app + "/") or name.endswith("/"):
                continue
            with archive.open(name) as handle:
                head = handle.read(8)
            if not is_macho(head):
                continue
            data = archive.read(name)
            slices = parse_macho(data)
            checked += 1
            relative = name[len(app) + 1:]
            arm = arm64_slice(slices)
            if arm is None:
                report.error(f"{relative}: no arm64 slice ({', '.join(s.cpu for s in slices)})")
                continue
            extra = [s.cpu for s in slices if s.cpu != "arm64"]
            if extra:
                report.warn(f"{relative}: also contains {', '.join(extra)}")
            if arm.platform == PLATFORM_TVOS_SIMULATOR:
                report.error(f"{relative}: built for the tvOS Simulator")
            elif arm.platform not in (None, PLATFORM_TVOS):
                report.error(f"{relative}: built for {PLATFORM_NAMES.get(arm.platform, arm.platform)}, not tvOS")
            elif arm.platform is None:
                report.warn(f"{relative}: no platform load command")
            if minimum and arm.minos and version_tuple(arm.minos) > version_tuple(minimum):
                message = f"{relative}: needs tvOS {arm.minos}, newer than the app's minimum {minimum}"
                if (comparisons.get(relative, {}).get("match")
                        and arm.platform == PLATFORM_TVOS and arm.minos == "100.0.0"
                        and facts["version"] == "3.5.7" and str(facts["build"]) == "88"
                        and version_tuple(minimum) == (18, 0, 0)):
                    report.warn(message + " (binary matches pinned upstream; OS compatibility unverified)")
                else:
                    report.error(message)
        facts["macho_files"] = checked

        # App Group in the app and the Top Shelf, for sideloaders to register.
        group_facts = {}
        bundles = [("app", app, info)]
        if top_shelf is not None:
            bundles.append(("Top Shelf", top_shelf[0], top_shelf[1]))
        for label, bundle, bundle_info in bundles:
            arm = check_bundle_binary(archive, bundle, bundle_info, label, report)
            if arm is None:
                continue
            if not arm.signed:
                report.error(f"{label}: executable has no code signature, so no App Group for sideloaders to read")
                continue
            entitlements = arm.entitlements or {}
            if entitlements.get("__unreadable__"):
                report.error(f"{label}: entitlements in the signature are not a readable plist")
                continue
            groups = entitlements.get(APP_GROUPS_KEY) or []
            group_facts[label] = groups
            if sorted(groups) != sorted(expected_groups):
                report.error(f"{label}: App Groups {groups} differ from {expected_groups}")
            others = sorted(k for k in entitlements if k != APP_GROUPS_KEY)
            if others:
                report.warn(f"{label}: also requests {', '.join(others)}; a free Apple ID can't provide these")
        facts["app_groups"] = group_facts
        preferred = f"group.{bundle_id}"
        if expected_groups and preferred not in expected_groups:
            report.warn(f"{preferred} is not among the App Groups; the Top Shelf then relies on "
                        "the re-signed profile to find its group")
    return report


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("ipa")
    parser.add_argument("--bundle-id", default="com.pyksel.nuviotvos")
    parser.add_argument("--entitlements", help="entitlements file whose App Groups the IPA must carry")
    parser.add_argument("--app-group", action="append", default=[], help="expected App Group (repeatable)")
    parser.add_argument("--report", help="write the result as JSON here")
    parser.add_argument("--no-language-tables", action="store_true",
                        help="don't require Languages/ (for an app without them)")
    parser.add_argument("--reference-ipa", help="preview only: compare all 27 anomalous framework binaries with the SHA-256-pinned official IPA")
    args = parser.parse_args(argv)

    expected = list(args.app_group)
    if args.entitlements:
        with open(args.entitlements, "rb") as handle:
            expected += plistlib.load(handle).get(APP_GROUPS_KEY, [])
    if not expected:
        parser.error("give --entitlements or --app-group")

    report = validate(args.ipa, args.bundle_id, sorted(set(expected)), language_tables=not args.no_language_tables,
                      reference_ipa=args.reference_ipa)
    result = {"ok": not report.errors, "errors": report.errors, "warnings": report.warnings, **report.facts}
    if args.report:
        with open(args.report, "w", encoding="utf-8") as handle:
            json.dump(result, handle, indent=2, sort_keys=True)
            handle.write("\n")

    for key in ("app", "bundle_id", "version", "build", "minimum_tvos", "sdk", "xcode",
                "extensions", "macho_files", "app_groups", "languages", "sha256"):
        if key in report.facts:
            print(f"{key}: {report.facts[key]}")
    if "reference_framework_comparisons" in report.facts:
        comparisons = report.facts["reference_framework_comparisons"]
        print(f"reference frameworks: {sum(v['match'] for v in comparisons.values())}/{len(REFERENCE_FRAMEWORKS)} matched")
    for warning in report.warnings:
        print(f"warning: {warning}")
    for error in report.errors:
        print(f"error: {error}")
    print("IPA validation " + ("passed" if not report.errors else f"failed ({len(report.errors)} errors)"))
    return 0 if not report.errors else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
