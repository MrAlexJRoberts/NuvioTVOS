"""Tests for scripts/validate_ipa.py, on IPAs built here from synthetic Mach-O files.

    python3 -I -m unittest discover -s scripts/tests -p 'test_*.py'
"""

import importlib.util
import os
import json
import plistlib
import struct
import sys
import tempfile
import unittest
import zipfile

SPEC = importlib.util.spec_from_file_location(
    "validate_ipa", os.path.join(os.path.dirname(__file__), "..", "validate_ipa.py"))
validate_ipa = importlib.util.module_from_spec(SPEC)
sys.modules["validate_ipa"] = validate_ipa  # dataclasses look their module up here
SPEC.loader.exec_module(validate_ipa)

GROUP = "group.com.pyksel.nuviotvos"
ARM64 = 0x0100000C
X86_64 = 0x01000007


def encode_version(text):
    major, minor, patch = (list(map(int, text.split("."))) + [0, 0])[:3]
    return (major << 16) | (minor << 8) | patch


def lc_str(cmd, name, header):
    """A load command carrying a path string (dylib or rpath), padded to 8 bytes."""
    raw = name.encode() + b"\0"
    size = len(header) + 8 + len(raw)
    size += (-size) % 8
    body = struct.pack("<II", cmd, size) + header + raw
    return body + b"\0" * (size - len(body))


def macho(platform=3, minos="18.0", entitlements=None, cpu=ARM64, signed=True, filetype=2,
          install_name=None, links=(), weak_links=(), text_size=None, exported=None, payload=b""):
    """A minimal 64-bit Mach-O: LC_BUILD_VERSION and, if signed, LC_CODE_SIGNATURE.

    Optional parts for link-graph tests: LC_ID_DYLIB (install_name), LC_LOAD_DYLIB
    (links), LC_LOAD_WEAK_DYLIB (weak_links), a __TEXT segment with a __text section
    of text_size bytes, LC_DYSYMTAB + LC_DYLD_EXPORTS_TRIE saying whether it exports
    anything (exported), and payload bytes after the commands (strings a dlopen uses).
    """
    commands = [struct.pack("<IIIIII", 0x32, 24, platform, encode_version(minos), encode_version("27.0"), 0)]
    if install_name is not None:
        commands.append(lc_str(0xD, install_name, struct.pack("<IIII", 24, 0, 0, 0)))
    for link in links:
        commands.append(lc_str(0xC, link, struct.pack("<IIII", 24, 0, 0, 0)))
    for link in weak_links:
        commands.append(lc_str(0x80000018, link, struct.pack("<IIII", 24, 0, 0, 0)))
    if text_size is not None:
        section = (b"__text".ljust(16, b"\0") + b"__TEXT".ljust(16, b"\0")
                   + struct.pack("<QQIIIIIIII", 0, text_size, 0, 0, 0, 0, 0, 0, 0, 0))
        segment = (struct.pack("<II", 0x19, 72 + len(section)) + b"__TEXT".ljust(16, b"\0")
                   + struct.pack("<QQQQiiII", 0, 0, 0, 0, 5, 5, 1, 0))
        commands.append(segment + section)
    trie = b""
    if exported is not None:
        # nextdefsym, and a trie whose root has a child edge when something is exported.
        commands.append(struct.pack("<II18I", 0xB, 80, 0, 0, 0, 1 if exported else 0, *([0] * 14)))
        trie = b"\x00\x01_f\x00\x05\x00\x00\x00\x00" if exported else b"\x00\x00"
        trie += b"\0" * ((-len(trie)) % 8)
        commands.append(struct.pack("<IIII", 0x80000033, 16, 0, len(trie)))  # dataoff patched below
    header_size, sign_cmd_size = 32, 16
    signature = b""
    if signed:
        xml = plistlib.dumps(entitlements or {})
        ent_blob = struct.pack(">II", 0xFADE7171, 8 + len(xml)) + xml
        signature = struct.pack(">IIIII", 0xFADE0CC0, 20 + len(ent_blob), 1, 5, 20) + ent_blob
        commands.append(None)  # placeholder for LC_CODE_SIGNATURE
    count = len(commands)
    size_of_commands = sum(16 if c is None else len(c) for c in commands)
    data_start = header_size + size_of_commands
    trie_off = data_start
    sign_off = trie_off + len(trie)
    built = []
    for command in commands:
        if command is None:
            built.append(struct.pack("<IIII", 0x1D, sign_cmd_size, sign_off + len(payload), len(signature)))
        elif struct.unpack("<I", command[:4])[0] == 0x80000033:
            built.append(struct.pack("<IIII", 0x80000033, 16, trie_off, len(trie)))
        else:
            built.append(command)
    body = b"".join(built)
    header = struct.pack("<IiiIIIII", 0xFEEDFACF, cpu, 0, filetype, count, len(body), 0, 0)
    return header + body + trie + payload + signature


def stub(minos="100.0", **overrides):
    """The shape Xcode embeds for each MPVKit static framework: an empty dylib."""
    name = overrides.pop("name", "Libmpv")
    options = dict(minos=minos, signed=False, filetype=6, install_name=f"@rpath/{name}.framework/{name}",
                   links=("/usr/lib/libSystem.B.dylib",), text_size=0, exported=False)
    options.update(overrides)
    return macho(**options)


def fat(*slices):
    """A fat binary of thin Mach-O files, each at a 16-byte aligned offset."""
    entries, payload = [], b""
    offset = 8 + 20 * len(slices)
    for cpu, data in slices:
        pad = (-offset) % 16
        payload += b"\0" * pad
        offset += pad
        entries.append(struct.pack(">iiIII", cpu, 0, offset, len(data), 4))
        payload += data
        offset += len(data)
    return struct.pack(">II", 0xCAFEBABE, len(slices)) + b"".join(entries) + payload


def info(bundle_id, executable, version="1.0", build="42", extension_point=None):
    plist = {
        "CFBundleIdentifier": bundle_id,
        "CFBundleExecutable": executable,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "MinimumOSVersion": "18.0",
        "DTPlatformName": "appletvos",
        "CFBundleSupportedPlatforms": ["AppleTVOS"],
        "UIDeviceFamily": [3],
    }
    if extension_point:
        plist["NSExtension"] = {"NSExtensionPointIdentifier": extension_point}
    return plistlib.dumps(plist)


class ValidateIPATests(unittest.TestCase):
    def build(self, *, app_bin=None, shelf_bin=None, shelf_info=None, framework=None, top_shelf=True,
              languages=("en", "fr", "sr-Latn"), frameworks=None):
        folder = tempfile.mkdtemp()
        path = os.path.join(folder, "NuvioTV.ipa")
        groups = {validate_ipa.APP_GROUPS_KEY: [GROUP]}
        with zipfile.ZipFile(path, "w") as archive:
            app = "Payload/NuvioTV.app"
            archive.writestr(f"{app}/Info.plist", info("com.pyksel.nuviotvos", "NuvioTV"))
            archive.writestr(f"{app}/NuvioTV", app_bin if app_bin is not None else macho(entitlements=groups))
            archive.writestr(f"{app}/Assets.car", b"not a binary")
            if languages is not None:
                archive.writestr(f"{app}/Languages/index.json", json.dumps(list(languages)))
                for tag in languages:
                    archive.writestr(f"{app}/Languages/{validate_ipa.language_table_name(tag)}", b"{}")
            if top_shelf:
                shelf = f"{app}/PlugIns/TopShelf.appex"
                archive.writestr(f"{shelf}/Info.plist", shelf_info or info(
                    "com.pyksel.nuviotvos.TopShelf", "TopShelf", extension_point="com.apple.tv-top-shelf"))
                archive.writestr(f"{shelf}/TopShelf", shelf_bin if shelf_bin is not None else macho(entitlements=groups))
            if framework is not None:
                archive.writestr(f"{app}/Frameworks/MPV.framework/MPV", framework)
            for relative, data in (frameworks or {}).items():
                archive.writestr(f"{app}/{relative}", data)
        self.addCleanup(lambda: (os.remove(path), os.rmdir(folder)))
        return path

    def run_validation(self, path):
        return validate_ipa.validate(path, "com.pyksel.nuviotvos", [GROUP])

    def test_a_correct_ipa_passes(self):
        report = self.run_validation(self.build(framework=macho(signed=False)))
        self.assertEqual(report.errors, [])
        self.assertEqual(report.facts["app_groups"], {"app": [GROUP], "Top Shelf": [GROUP]})
        self.assertEqual(report.facts["macho_files"], 3)
        self.assertEqual(report.facts["languages"], 3)
        self.assertEqual(len(report.facts["sha256"]), 64)

    def test_a_top_shelf_without_the_app_group_fails(self):
        report = self.run_validation(self.build(shelf_bin=macho(entitlements={})))
        self.assertTrue(any("Top Shelf: App Groups []" in e for e in report.errors), report.errors)

    def test_an_unsigned_executable_fails(self):
        report = self.run_validation(self.build(app_bin=macho(signed=False)))
        self.assertTrue(any("app: executable has no code signature" in e for e in report.errors), report.errors)

    def test_a_simulator_build_fails(self):
        groups = {validate_ipa.APP_GROUPS_KEY: [GROUP]}
        report = self.run_validation(self.build(app_bin=macho(platform=8, entitlements=groups)))
        self.assertTrue(any("tvOS Simulator" in e for e in report.errors), report.errors)

    def test_a_framework_needing_newer_tvos_fails(self):
        report = self.run_validation(self.build(framework=macho(minos="26.0", signed=False)))
        self.assertTrue(any("needs tvOS 26.0" in e for e in report.errors), report.errors)

    # Inert stubs and the link graph (see the validate_ipa module docstring).
    GROUPS = {validate_ipa.APP_GROUPS_KEY: [GROUP]}
    LIBMPV = "Frameworks/Libmpv.framework/Libmpv"

    def test_an_unlinked_empty_stub_needing_tvos_100_only_warns(self):
        report = self.run_validation(self.build(frameworks={self.LIBMPV: stub()}))
        self.assertEqual(report.errors, [])
        self.assertEqual(report.facts["inert_stubs"], [self.LIBMPV])
        self.assertTrue(any("inert stub" in w for w in report.warnings), report.warnings)

    def test_twenty_seven_stubs_like_the_official_ipa_pass(self):
        names = ["Libass", "Libavcodec", "Libmpv", "gnutls", "nettle"] + [f"Lib{i}" for i in range(22)]
        frameworks = {f"Frameworks/{n}.framework/{n}": stub(name=n) for n in names}
        report = self.run_validation(self.build(frameworks=frameworks))
        self.assertEqual(report.errors, [])
        self.assertEqual(len(report.facts["inert_stubs"]), 27)

    def test_a_stub_the_app_links_fails(self):
        app = macho(entitlements=self.GROUPS, links=("@rpath/Libmpv.framework/Libmpv",))
        report = self.run_validation(self.build(app_bin=app, frameworks={self.LIBMPV: stub()}))
        self.assertTrue(any("needs tvOS 100.0.0" in e and "NuvioTV links it" in e for e in report.errors),
                        report.errors)

    def test_a_stub_the_app_weakly_links_fails(self):
        app = macho(entitlements=self.GROUPS, weak_links=("@rpath/Libmpv.framework/Libmpv",))
        report = self.run_validation(self.build(app_bin=app, frameworks={self.LIBMPV: stub()}))
        self.assertTrue(any("NuvioTV links it" in e for e in report.errors), report.errors)

    def test_a_stub_another_framework_links_fails(self):
        other = macho(signed=False, filetype=6, install_name="@rpath/Other.framework/Other",
                      links=("@rpath/Libmpv.framework/Libmpv",), text_size=64, exported=True)
        report = self.run_validation(self.build(frameworks={
            self.LIBMPV: stub(), "Frameworks/Other.framework/Other": other}))
        self.assertTrue(any("Frameworks/Other.framework/Other links it" in e for e in report.errors), report.errors)

    def test_a_stub_named_for_dlopen_fails(self):
        app = macho(entitlements=self.GROUPS, payload=b"\0Libmpv.framework/Libmpv\0")
        report = self.run_validation(self.build(app_bin=app, frameworks={self.LIBMPV: stub()}))
        self.assertTrue(any("NuvioTV names it (dlopen)" in e for e in report.errors), report.errors)

    def test_a_longer_name_containing_the_stub_name_is_not_a_reference(self):
        # AetherLibavcodec.framework/AetherLibavcodec contains "Libavcodec.framework/...".
        app = macho(entitlements=self.GROUPS, payload=b"\0AetherLibmpv.framework/AetherLibmpv\0")
        report = self.run_validation(self.build(app_bin=app, frameworks={self.LIBMPV: stub()}))
        self.assertEqual(report.errors, [])

    def test_a_too_new_framework_with_code_fails(self):
        report = self.run_validation(self.build(frameworks={self.LIBMPV: stub(text_size=4096)}))
        self.assertTrue(any("it has code" in e for e in report.errors), report.errors)

    def test_a_too_new_framework_that_exports_fails(self):
        report = self.run_validation(self.build(frameworks={self.LIBMPV: stub(exported=True)}))
        self.assertTrue(any("it exports symbols" in e for e in report.errors), report.errors)

    def test_a_too_new_framework_without_symbol_tables_fails(self):
        report = self.run_validation(self.build(frameworks={self.LIBMPV: stub(exported=None)}))
        self.assertTrue(any("its exports are unknown" in e for e in report.errors), report.errors)

    def test_a_too_new_framework_without_a_text_section_fails(self):
        report = self.run_validation(self.build(frameworks={self.LIBMPV: stub(text_size=None)}))
        self.assertTrue(any("its code size is unknown" in e for e in report.errors), report.errors)

    def test_a_too_new_executable_fails_even_if_empty(self):
        report = self.run_validation(self.build(frameworks={self.LIBMPV: stub(filetype=2)}))
        self.assertTrue(any("it is not a dylib" in e for e in report.errors), report.errors)

    def test_a_too_new_loose_dylib_fails(self):
        report = self.run_validation(self.build(frameworks={"Frameworks/libstub.dylib": stub()}))
        self.assertTrue(any("it is not a framework binary" in e for e in report.errors), report.errors)

    def test_a_simulator_stub_still_fails(self):
        report = self.run_validation(self.build(frameworks={self.LIBMPV: stub(platform=8)}))
        self.assertTrue(any("tvOS Simulator" in e for e in report.errors), report.errors)

    def test_a_missing_linked_framework_fails(self):
        app = macho(entitlements=self.GROUPS, links=("@rpath/Gone.framework/Gone", "/usr/lib/libSystem.B.dylib"))
        report = self.run_validation(self.build(app_bin=app))
        self.assertTrue(any("links @rpath/Gone.framework/Gone, which is not in the app" in e
                            for e in report.errors), report.errors)
        self.assertFalse(any("libSystem" in e for e in report.errors), report.errors)

    def test_a_missing_weakly_linked_framework_warns(self):
        app = macho(entitlements=self.GROUPS, weak_links=("@rpath/Gone.framework/Gone",))
        report = self.run_validation(self.build(app_bin=app))
        self.assertEqual(report.errors, [])
        self.assertTrue(any("weakly links @rpath/Gone.framework/Gone" in w for w in report.warnings),
                        report.warnings)

    def test_an_extension_resolves_its_own_and_the_apps_frameworks(self):
        shelf = macho(entitlements=self.GROUPS, links=("@rpath/Own.framework/Own", "@rpath/Shared.framework/Shared"))
        lib = macho(signed=False, filetype=6, text_size=16, exported=True)
        report = self.run_validation(self.build(shelf_bin=shelf, frameworks={
            "PlugIns/TopShelf.appex/Frameworks/Own.framework/Own": lib,
            "Frameworks/Shared.framework/Shared": lib}))
        self.assertEqual(report.errors, [])

    def test_the_export_trie_reader(self):
        self.assertFalse(validate_ipa.trie_exports_anything(b""))
        self.assertFalse(validate_ipa.trie_exports_anything(b"\x00\x00" + b"\0" * 6))
        self.assertTrue(validate_ipa.trie_exports_anything(b"\x00\x01_f\x00\x05"))
        self.assertTrue(validate_ipa.trie_exports_anything(b"\x03\x00\x00\x00\x00"))
        self.assertTrue(validate_ipa.trie_exports_anything(b"\x80"))  # truncated

    def test_the_reference_option_is_gone(self):
        with self.assertRaises(SystemExit):
            validate_ipa.main([self.build(), "--app-group", GROUP, "--reference-ipa", "x.ipa"])

    def test_a_missing_arm64_slice_fails(self):
        report = self.run_validation(self.build(framework=macho(cpu=X86_64, signed=False)))
        self.assertTrue(any("no arm64 slice" in e for e in report.errors), report.errors)

    def test_an_extra_slice_only_warns(self):
        both = fat((X86_64, macho(cpu=X86_64, platform=8, signed=False)), (ARM64, macho(signed=False)))
        report = self.run_validation(self.build(framework=both))
        self.assertEqual(report.errors, [])
        self.assertTrue(any("also contains x86_64" in w for w in report.warnings), report.warnings)

    def test_mismatched_extension_versions_fail(self):
        shelf_info = info("com.pyksel.nuviotvos.TopShelf", "TopShelf", build="41",
                          extension_point="com.apple.tv-top-shelf")
        report = self.run_validation(self.build(shelf_info=shelf_info))
        self.assertTrue(any("CFBundleVersion" in e for e in report.errors), report.errors)

    def test_a_missing_top_shelf_fails(self):
        report = self.run_validation(self.build(top_shelf=False))
        self.assertTrue(any("no Top Shelf extension" in e for e in report.errors), report.errors)

    def test_extra_entitlements_warn(self):
        extra = {validate_ipa.APP_GROUPS_KEY: [GROUP], "aps-environment": "development"}
        report = self.run_validation(self.build(app_bin=macho(entitlements=extra)))
        self.assertEqual(report.errors, [])
        self.assertTrue(any("aps-environment" in w for w in report.warnings), report.warnings)

    def test_missing_language_tables_fail(self):
        report = self.run_validation(self.build(languages=None))
        self.assertTrue(any("Generate Language Tables" in e for e in report.errors), report.errors)

    def test_a_language_listed_without_its_table_fails(self):
        path = self.build()
        # Rewrite the index to list a language with no table.
        folder = tempfile.mkdtemp()
        broken = os.path.join(folder, "broken.ipa")
        with zipfile.ZipFile(path) as source, zipfile.ZipFile(broken, "w") as target:
            for item in source.infolist():
                data = source.read(item.filename)
                if item.filename.endswith("Languages/index.json"):
                    data = json.dumps(["en", "de"]).encode()
                target.writestr(item, data)
        self.addCleanup(lambda: (os.remove(broken), os.rmdir(folder)))
        report = self.run_validation(broken)
        self.assertTrue(any("lacks tables for de" in e for e in report.errors), report.errors)

    def test_table_names_match_the_generator(self):
        self.assertEqual(validate_ipa.language_table_name("sr-Latn"), "lang-sr-Latn.json")
        self.assertEqual(validate_ipa.language_table_name("zh_Hans"), "lang-zh_Hans.json")
        self.assertEqual(validate_ipa.language_table_name("x/y"), "lang-x_y.json")

    def test_a_java_class_file_is_not_mistaken_for_mach_o(self):
        self.assertFalse(validate_ipa.is_macho(struct.pack(">IHH", 0xCAFEBABE, 0, 65)))

    def test_command_line_reads_groups_from_the_entitlements_file(self):
        path = self.build()
        folder = os.path.dirname(path)
        entitlements = os.path.join(folder, "TopShelf.entitlements")
        report_path = os.path.join(folder, "report.json")
        with open(entitlements, "wb") as handle:
            plistlib.dump({validate_ipa.APP_GROUPS_KEY: [GROUP]}, handle)
        self.addCleanup(os.remove, entitlements)
        self.addCleanup(os.remove, report_path)
        status = validate_ipa.main([path, "--entitlements", entitlements, "--report", report_path])
        self.assertEqual(status, 0)


if __name__ == "__main__":
    unittest.main()
