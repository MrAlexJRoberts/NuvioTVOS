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
from unittest.mock import patch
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


def macho(platform=3, minos="18.0", entitlements=None, cpu=ARM64, signed=True):
    """A minimal 64-bit Mach-O: LC_BUILD_VERSION and, if signed, LC_CODE_SIGNATURE."""
    build = struct.pack("<IIIIII", 0x32, 24, platform, encode_version(minos), encode_version("27.0"), 0)
    commands = [build]
    header_size, sign_cmd_size = 32, 16
    signature = b""
    if signed:
        xml = plistlib.dumps(entitlements or {})
        ent_blob = struct.pack(">II", 0xFADE7171, 8 + len(xml)) + xml
        signature = struct.pack(">IIIII", 0xFADE0CC0, 20 + len(ent_blob), 1, 5, 20) + ent_blob
        dataoff = header_size + len(build) + sign_cmd_size
        commands.append(struct.pack("<IIII", 0x1D, sign_cmd_size, dataoff, len(signature)))
    body = b"".join(commands)
    header = struct.pack("<IiiIIIII", 0xFEEDFACF, cpu, 0, 2, len(commands), len(body), 0, 0)
    return header + body + signature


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
              languages=("en", "fr", "sr-Latn")):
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

    def make_reference(self, *, replacements=None, omitted=(), extra=None, version="3.5.7", build="88"):
        source = self.build()
        target = os.path.join(os.path.dirname(source), "reference.ipa")
        self.addCleanup(os.remove, target)
        with zipfile.ZipFile(source) as src, zipfile.ZipFile(target, "w") as dst:
            for item in src.infolist():
                data = src.read(item.filename)
                if item.filename.endswith("/Info.plist"):
                    value = plistlib.loads(data)
                    value.update(CFBundleShortVersionString=version, CFBundleVersion=build)
                    data = plistlib.dumps(value)
                dst.writestr(item, data)
            for relative in sorted(validate_ipa.REFERENCE_FRAMEWORKS):
                if relative not in omitted:
                    dst.writestr("Payload/NuvioTV.app/" + relative,
                                 (replacements or {}).get(relative, macho(minos="100.0", signed=False)))
            if extra:
                dst.writestr("Payload/NuvioTV.app/" + extra, macho(minos="100.0", signed=False))
        return target

    def compare_ipa(self, candidate, reference):
        # Only fixture tests substitute the hard-coded production reference digest.
        with patch.object(validate_ipa, "REFERENCE_SHA256", validate_ipa.file_sha256(reference)):
            return validate_ipa.validate(candidate, "com.pyksel.nuviotvos", [GROUP], reference_ipa=reference)

    def test_reference_strict_default_and_all_27_exact_matches(self):
        ref = self.make_reference()
        candidate = self.make_reference()
        self.assertEqual(len(self.run_validation(candidate).errors), 27)
        report = self.compare_ipa(candidate, ref)
        self.assertEqual(report.errors, [])
        self.assertEqual(len(report.warnings), 27)
        comparisons = report.facts["reference_framework_comparisons"]
        self.assertEqual(len(comparisons), 27)
        self.assertTrue(all(c["match"] and c["method"] == "exact" for c in comparisons.values()))

    def test_wrong_reference_hash_fails(self):
        ref = self.make_reference()
        report = validate_ipa.validate(ref, "com.pyksel.nuviotvos", [GROUP], reference_ipa=ref)
        self.assertTrue(any("SHA-256 differs" in e for e in report.errors))

    def test_same_metadata_but_different_bytes_fail(self):
        ref = self.make_reference()
        target = self.make_reference(replacements={"Frameworks/Libmpv.framework/Libmpv":
                                                    macho(minos="100.0", signed=False) + b"changed"})
        report = self.compare_ipa(target, ref)
        self.assertTrue(any("differs from the pinned" in e for e in report.errors))

    def test_missing_framework_fails(self):
        report = self.compare_ipa(self.make_reference(omitted=("Frameworks/Libmpv.framework/Libmpv",)),
                                  self.make_reference())
        self.assertTrue(any("missing pinned" in e for e in report.errors))

    def test_lowered_minos_does_not_hide_binary_change(self):
        target = self.make_reference(replacements={"Frameworks/Libmpv.framework/Libmpv":
                                                    macho(minos="18.0", signed=False)})
        self.assertTrue(self.compare_ipa(target, self.make_reference()).errors)

    def test_unknown_framework_and_simulator_fail(self):
        ref = self.make_reference()
        target = self.make_reference(extra="Frameworks/Unknown.framework/Unknown",
                                     replacements={"Frameworks/Libmpv.framework/Libmpv":
                                                   macho(platform=8, minos="100.0", signed=False)})
        errors = self.compare_ipa(target, ref).errors
        self.assertTrue(any("tvOS Simulator" in e for e in errors))
        self.assertTrue(any("Unknown.framework" in e for e in errors))

    def test_other_version_and_build_still_fail(self):
        ref = self.make_reference()
        for candidate in (self.make_reference(version="3.5.8"), self.make_reference(build="89")):
            self.assertEqual(len(self.compare_ipa(candidate, ref).errors), 27)

    def test_signature_removal_requires_exact_remaining_bytes(self):
        # Exercise the comparison logic without claiming Apple codesign runs on Linux.
        with patch.object(validate_ipa, "unsigned_bytes", side_effect=[b"same", b"same"]):
            self.assertEqual(validate_ipa.compare_reference(b"first", b"second")["method"],
                             "exact-after-signature-removal")
        with patch.object(validate_ipa, "unsigned_bytes", side_effect=[b"same", b"changed"]):
            self.assertFalse(validate_ipa.compare_reference(b"first", b"second")["match"])
        with patch.object(validate_ipa, "unsigned_bytes", side_effect=ValueError("tool failed")):
            self.assertFalse(validate_ipa.compare_reference(b"first", b"second")["match"])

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
