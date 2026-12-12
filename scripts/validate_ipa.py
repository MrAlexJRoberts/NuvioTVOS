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
    with a minimum tvOS no newer than the app's. The one exception is an inert
    stub (see below), which is reported as a warning
  - every @rpath/@executable_path/@loader_path library a Mach-O links is in the
    app: a missing one stops dyld at launch (error), or for a weak link, silently
    disables what needs it (warning)
  - the app and the Top Shelf executables both carry exactly the App Group from
    --entitlements, which sideloaders (atvloadly's Impactor, AltStore, SideStore)
    read when they re-sign; without it the Top Shelf stays empty
  - the app's strings: Languages/index.json and one table per language it lists,
    written by the "Generate Language Tables" build phase (--no-language-tables skips)

Inert stubs. MPVKit ships its libraries as static xcframeworks whose Info.plist
says MinimumOSVersion 100.0 (MPVKit/Sources/BuildScripts/XCFrameworkBuild/base.swift,
for App Store upload of static frameworks). Their code is linked into
MPVKitDynamic; Xcode still embeds a framework for each, as an empty dylib whose
LC_BUILD_VERSION says tvOS 100.0. The official upstream IPA carries the same 27.
dyld can only run code from a dylib that something loads, so a dylib whose
minimum tvOS is too new is accepted (with a warning) only when the IPA itself
shows it can never matter: it is an MH_DYLIB, its __TEXT,__text is empty, it
exports nothing, no Mach-O in the app links its install name, and no Mach-O in
the app contains its framework path (which a dlopen would need). Anything else
with a too-new minimum is an error.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import posixpath
import re
import struct
import sys
import zipfile
from dataclasses import dataclass, field

APP_GROUPS_KEY = "com.apple.security.application-groups"
TOP_SHELF_POINT = "com.apple.tv-top-shelf"

FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC = 0xFEEDFACE
MH_DYLIB = 0x6
CPU_TYPE_ARM64 = 0x0100000C
LC_REQ_DYLD = 0x80000000
LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x2
LC_DYSYMTAB = 0xB
LC_LOAD_DYLIB = 0xC
LC_ID_DYLIB = 0xD
LC_LOAD_WEAK_DYLIB = 0x18 | LC_REQ_DYLD
LC_RPATH = 0x1C | LC_REQ_DYLD
LC_REEXPORT_DYLIB = 0x1F | LC_REQ_DYLD
LC_LAZY_LOAD_DYLIB = 0x20
LC_LOAD_UPWARD_DYLIB = 0x23 | LC_REQ_DYLD
LC_DYLD_INFO = 0x22
LC_DYLD_INFO_ONLY = 0x22 | LC_REQ_DYLD
LC_DYLD_EXPORTS_TRIE = 0x33 | LC_REQ_DYLD
LC_CODE_SIGNATURE = 0x1D
LC_VERSION_MIN_TVOS = 0x2F
LC_BUILD_VERSION = 0x32
LINK_COMMANDS = {LC_LOAD_DYLIB: False, LC_REEXPORT_DYLIB: False, LC_LAZY_LOAD_DYLIB: False,
                 LC_LOAD_UPWARD_DYLIB: False, LC_LOAD_WEAK_DYLIB: True}
PLATFORM_TVOS = 3
PLATFORM_TVOS_SIMULATOR = 8
PLATFORM_NAMES = {1: "macOS", 2: "iOS", 3: "tvOS", 4: "watchOS", 6: "Mac Catalyst",
                  7: "iOS Simulator", 8: "tvOS Simulator", 9: "watchOS Simulator",
                  11: "visionOS", 12: "visionOS Simulator"}
CPU_NAMES = {CPU_TYPE_ARM64: "arm64", 0x01000007: "x86_64", 12: "arm", 7: "i386"}
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_EMBEDDED_ENTITLEMENTS = 0xFADE7171
CSSLOT_ENTITLEMENTS = 5


@dataclass
class Slice:
    cpu: str
    cpu_subtype: int
    platform: int | None = None
    minos: str | None = None
    entitlements: dict | None = None
    signed: bool = False
    filetype: int | None = None
    install_name: str | None = None
    links: list[tuple[str, bool]] = field(default_factory=list)  # (path, weak)
    text_size: int | None = None
    exports: bool | None = None  # None: couldn't tell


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


def c_string(data: bytes, start: int, end: int) -> str:
    raw = data[start:end]
    return raw.split(b"\0", 1)[0].decode("utf-8", "replace")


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


def trie_exports_anything(trie: bytes) -> bool:
    """True unless the export trie's root has no symbol and no children.

    Root node: ULEB128 terminal size (0 = no symbol here), then a child count byte.
    """
    if not trie:
        return False
    terminal, shift, index = 0, 0, 0
    while index < len(trie):
        byte = trie[index]
        index += 1
        terminal |= (byte & 0x7F) << shift
        shift += 7
        if not byte & 0x80:
            break
    else:
        return True  # truncated: assume it exports something
    if terminal:
        return True
    if index >= len(trie):
        return True
    return trie[index] != 0


def parse_thin(data: bytes, start: int, cpu: int, subtype: int) -> Slice:
    result = Slice(cpu=CPU_NAMES.get(cpu, hex(cpu)), cpu_subtype=subtype)
    magic = struct.unpack("<I", data[start:start + 4])[0]
    header_size = 32 if magic == MH_MAGIC_64 else 28
    if magic not in (MH_MAGIC_64, MH_MAGIC):
        return result
    _, cputype, cpusubtype, filetype, ncmds, _sizeofcmds, _flags = struct.unpack(
        "<IiiIIII", data[start:start + 28])
    result.cpu = CPU_NAMES.get(cputype, hex(cputype))
    result.cpu_subtype = cpusubtype & 0xFFFFFF
    result.filetype = filetype
    external_defined = None
    trie_exports = None
    offset = start + header_size
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack("<II", data[offset:offset + 8])
        if cmdsize < 8:
            break
        end = offset + cmdsize
        if cmd == LC_BUILD_VERSION:
            platform, minos = struct.unpack("<II", data[offset + 8:offset + 16])
            result.platform, result.minos = platform, decode_version(minos)
        elif cmd == LC_VERSION_MIN_TVOS and result.platform is None:
            (version,) = struct.unpack("<I", data[offset + 8:offset + 12])
            result.platform, result.minos = PLATFORM_TVOS, decode_version(version)
        elif cmd == LC_CODE_SIGNATURE:
            dataoff, datasize = struct.unpack("<II", data[offset + 8:offset + 16])
            result.entitlements, result.signed = parse_entitlements(data, start, dataoff, datasize)
        elif cmd == LC_ID_DYLIB:
            (name_offset,) = struct.unpack("<I", data[offset + 8:offset + 12])
            result.install_name = c_string(data, offset + name_offset, end)
        elif cmd in LINK_COMMANDS:
            (name_offset,) = struct.unpack("<I", data[offset + 8:offset + 12])
            result.links.append((c_string(data, offset + name_offset, end), LINK_COMMANDS[cmd]))
        elif cmd == LC_SEGMENT_64:
            segment = data[offset + 8:offset + 24].rstrip(b"\0")
            (nsects,) = struct.unpack("<I", data[offset + 64:offset + 68])
            section = offset + 72
            for _s in range(nsects):
                sectname = data[section:section + 16].rstrip(b"\0")
                segname = data[section + 16:section + 32].rstrip(b"\0")
                (size,) = struct.unpack("<Q", data[section + 40:section + 48])
                if segment == b"__TEXT" and segname == b"__TEXT" and sectname == b"__text":
                    result.text_size = size
                section += 80
            if segment == b"__TEXT" and result.text_size is None:
                result.text_size = 0
        elif cmd == LC_DYSYMTAB:
            # cmd, cmdsize, ilocalsym, nlocalsym, iextdefsym, nextdefsym, ...
            (external_defined,) = struct.unpack("<I", data[offset + 20:offset + 24])
        elif cmd == LC_DYLD_EXPORTS_TRIE:
            dataoff, datasize = struct.unpack("<II", data[offset + 8:offset + 16])
            trie_exports = trie_exports_anything(data[start + dataoff:start + dataoff + datasize])
        elif cmd in (LC_DYLD_INFO, LC_DYLD_INFO_ONLY):
            export_off, export_size = struct.unpack("<II", data[offset + 40:offset + 48])
            trie_exports = trie_exports_anything(data[start + export_off:start + export_off + export_size])
        offset = end
    if external_defined is not None or trie_exports is not None:
        result.exports = bool(external_defined) or bool(trie_exports)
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


def resolve_link(link: str, loader: str) -> list[str] | None:
    """App-relative paths dyld could find a bundled library at; None for system paths.

    `loader` is the app-relative path of the Mach-O that links `link`. Bundled
    libraries live in the app's Frameworks/, which every target's run paths
    (@executable_path/Frameworks, @executable_path/../../Frameworks for an
    extension, @loader_path/Frameworks) lead to; an extension may also carry its own.
    """
    parts = loader.split("/")
    extension = "/".join(parts[:2]) if parts[0] == "PlugIns" and len(parts) > 2 else ""
    if link.startswith("@rpath/"):
        rest = link[len("@rpath/"):]
        candidates = ["Frameworks/" + rest]
        if extension:
            candidates.append(f"{extension}/Frameworks/{rest}")
        return [posixpath.normpath(c) for c in candidates]
    if link.startswith("@loader_path/"):
        return [posixpath.normpath(posixpath.join(posixpath.dirname(loader), link[len("@loader_path/"):]))]
    if link.startswith("@executable_path/"):
        # The app's executable sits at the app root; an extension's at PlugIns/X.appex/.
        return [posixpath.normpath(posixpath.join(extension, link[len("@executable_path/"):]))]
    return None


def framework_path_pattern(relative: str) -> re.Pattern[bytes] | None:
    """Bytes a dlopen of this framework would have to name: `Name.framework/Name`."""
    match = re.fullmatch(r"(?:.*/)?([^/]+)\.framework/([^/]+)", relative)
    if not match:
        return None
    needle = re.escape(f"{match.group(1)}.framework/{match.group(2)}".encode())
    # Not preceded by a name character, so "AetherLibavcodec.framework/AetherLibavcodec"
    # does not count as naming "Libavcodec.framework/Libavcodec".
    return re.compile(rb"(?<![A-Za-z0-9_.+-])" + needle)


def validate(ipa_path: str, bundle_id: str, expected_groups: list[str], language_tables: bool = True) -> Report:
    report = Report()
    report.facts["sha256"] = file_sha256(ipa_path)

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

        # Every Mach-O, read once: platform and architecture now; the link graph after.
        machos: dict[str, Slice] = {}
        contents: dict[str, bytes] = {}
        for name in names:
            if not name.startswith(app + "/") or name.endswith("/"):
                continue
            with archive.open(name) as handle:
                head = handle.read(8)
            if not is_macho(head):
                continue
            data = archive.read(name)
            slices = parse_macho(data)
            relative = name[len(app) + 1:]
            arm = arm64_slice(slices)
            if arm is None:
                report.error(f"{relative}: no arm64 slice ({', '.join(s.cpu for s in slices)})")
                continue
            machos[relative] = arm
            contents[relative] = data
            extra = [s.cpu for s in slices if s.cpu != "arm64"]
            if extra:
                report.warn(f"{relative}: also contains {', '.join(extra)}")
            if arm.platform == PLATFORM_TVOS_SIMULATOR:
                report.error(f"{relative}: built for the tvOS Simulator")
            elif arm.platform not in (None, PLATFORM_TVOS):
                report.error(f"{relative}: built for {PLATFORM_NAMES.get(arm.platform, arm.platform)}, not tvOS")
            elif arm.platform is None:
                report.warn(f"{relative}: no platform load command")
        facts["macho_files"] = len(machos)

        # Link graph: what each bundled Mach-O loads, resolved inside the app.
        linked: dict[str, list[str]] = {}
        for loader, arm in machos.items():
            for link, weak in arm.links:
                candidates = resolve_link(link, loader)
                if candidates is None:
                    continue
                target = next((c for c in candidates if c in machos), None)
                if target is not None:
                    linked.setdefault(target, []).append(loader)
                elif weak:
                    report.warn(f"{loader}: weakly links {link}, which is not in the app")
                else:
                    report.error(f"{loader}: links {link}, which is not in the app; dyld stops at launch")

        # Minimum tvOS, with the inert-stub exception explained in the module docstring.
        inert = []
        for relative, arm in machos.items():
            if not (minimum and arm.minos and version_tuple(arm.minos) > version_tuple(minimum)):
                continue
            message = f"{relative}: needs tvOS {arm.minos}, newer than the app's minimum {minimum}"
            reasons = []
            if arm.filetype != MH_DYLIB:
                reasons.append("it is not a dylib")
            if arm.text_size != 0:
                reasons.append("it has code" if arm.text_size else "its code size is unknown")
            if arm.exports is not False:
                reasons.append("it exports symbols" if arm.exports else "its exports are unknown")
            if relative in linked:
                reasons.append(f"{', '.join(sorted(linked[relative]))} links it")
            pattern = framework_path_pattern(relative)
            if pattern is None:
                reasons.append("it is not a framework binary")
            else:
                naming = sorted(other for other, data in contents.items()
                                if other != relative and pattern.search(data))
                if naming:
                    reasons.append(f"{', '.join(naming)} names it (dlopen)")
            if reasons:
                report.error(f"{message} ({'; '.join(reasons)})")
            else:
                inert.append(relative)
                report.warn(f"{message}: inert stub (no code, no exports, not linked or named "
                            "by any binary in the app), so dyld never loads it")
        facts["inert_stubs"] = sorted(inert)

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
    args = parser.parse_args(argv)

    expected = list(args.app_group)
    if args.entitlements:
        with open(args.entitlements, "rb") as handle:
            expected += plistlib.load(handle).get(APP_GROUPS_KEY, [])
    if not expected:
        parser.error("give --entitlements or --app-group")

    report = validate(args.ipa, args.bundle_id, sorted(set(expected)), language_tables=not args.no_language_tables)
    result = {"ok": not report.errors, "errors": report.errors, "warnings": report.warnings, **report.facts}
    if args.report:
        with open(args.report, "w", encoding="utf-8") as handle:
            json.dump(result, handle, indent=2, sort_keys=True)
            handle.write("\n")

    for key in ("app", "bundle_id", "version", "build", "minimum_tvos", "sdk", "xcode",
                "extensions", "macho_files", "app_groups", "languages", "sha256"):
        if key in report.facts:
            print(f"{key}: {report.facts[key]}")
    if "inert_stubs" in report.facts:
        print(f"inert stubs: {len(report.facts['inert_stubs'])}")
    for warning in report.warnings:
        print(f"warning: {warning}")
    for error in report.errors:
        print(f"error: {error}")
    print("IPA validation " + ("passed" if not report.errors else f"failed ({len(report.errors)} errors)"))
    return 0 if not report.errors else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
