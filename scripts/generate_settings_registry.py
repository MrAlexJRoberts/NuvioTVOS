#!/usr/bin/env python3
"""Builds the typed settings registry (`SettingsRegistry+Generated.swift`) from the app's
`@AppStorage(SettingsKey.…)` declarations.

Run it after adding a setting or changing a default:

    python3 scripts/generate_settings_registry.py

`--check` compares only, and exits 1 when the file is out of date **or two declarations
of one setting disagree on its default** (each view would then show a different value
for the same unset setting).

For each `SettingsKey` it records:
- the value type and default, when every declaration gives the same literal
  (`true`, `12`, `0.5`, `"Auto"`); `.expression` when the default is code;
- the store: `.profile` (the profile's settings, the app's default `AppStorage`
  store) or `.global` (`store: .standard`);
- the Settings pages it appears on, from where its view lives (as the search list
  works it out).
"""
from __future__ import annotations

import argparse
import importlib.util
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "tvosApp/NuvioTV/Sources"
SETTINGS = SOURCES / "UI/Settings/SettingsView.swift"
OUTPUT = SOURCES / "Core/Settings/SettingsRegistry+Generated.swift"

_spec = importlib.util.spec_from_file_location("settings_search", Path(__file__).with_name("generate_settings_search_index.py"))
search = importlib.util.module_from_spec(_spec)
sys.modules["settings_search"] = search
_spec.loader.exec_module(search)

DECLARATION = re.compile(
    r'@AppStorage\(\s*SettingsKey\.([A-Za-z0-9_]+)\s*(?:,\s*store:\s*([^)]+?))?\s*\)'
    r'\s*(?:(?:private|fileprivate|public|internal)\s+)?(?:\(set\)\s*)?var\s+([A-Za-z0-9_]+)'
    r'\s*(?::\s*([A-Za-z0-9_.?]+))?\s*=\s*([^\n]+)'
)
BOOL = re.compile(r'^(true|false)$')
INT = re.compile(r'^-?\d+$')
DOUBLE = re.compile(r'^-?\d+\.\d+$')
STRING = re.compile(r'^"((?:[^"\\]|\\.)*)"$')


def literal(default: str, annotation: str | None) -> tuple[str, str]:
    """(kind, Swift literal) for a default; kind is bool/int/double/string/expression."""
    value = default.split("//")[0].strip()
    if annotation in ("Double", "CGFloat") and INT.match(value):
        return "double", value + ".0"
    for kind, pattern in (("bool", BOOL), ("int", INT), ("double", DOUBLE), ("string", STRING)):
        if pattern.match(value):
            return kind, value
    # `.quality` with a `: StreamSortOption` annotation and `StreamSortOption.quality.rawValue`
    # name the same value.
    if value.startswith(".") and annotation:
        value = annotation.rstrip("?") + value
    return "expression", re.sub(r'\.rawValue$', "", value)


def category_cases(source: str) -> dict[str, str]:
    """`SettingsCategory` raw value -> case name."""
    body = source[source.index("enum SettingsCategory"):]
    body = body[: body.index("\n}\n")]
    return {raw: case for case, raw in re.findall(r'case ([a-zA-Z]+) = "([^"]+)"', body)}


def key_list(source: str, name: str) -> list[str]:
    m = re.search(r'static let ' + name + r'\s*=\s*(?:Set\()?\[', source)
    end = search.match_close(search.mask(source), source.index("[", m.start()))
    return re.findall(r'\b([a-zA-Z][A-Za-z0-9_]*)\b', source[m.end(): end])


def build() -> tuple[str, list[str]]:
    settings_source = SETTINGS.read_text(encoding="utf-8")
    keys = search.settings_keys(settings_source)
    # Keys declared in `extension SettingsKey { … }` elsewhere (AniList, MAL, Kitsu…).
    for path in sorted(SOURCES.rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        for ext in re.finditer(r'^extension SettingsKey \{', text, re.M):
            body = text[ext.end(): search.match_close(search.mask(text), ext.end() - 1)]
            keys.update(re.findall(r'static let ([A-Za-z0-9_]+)\s*=\s*"([^"]+)"', body))
    masked = search.mask(settings_source)
    structs = search.structs_of(settings_source, masked)
    location, _ = search.view_locations(settings_source, masked, structs)
    cases = category_cases(settings_source)
    order = list(cases.values())
    all_keys = set(key_list(settings_source, "all"))

    found: dict[str, list[dict]] = {}
    for path in sorted(SOURCES.rglob("*.swift")):
        if path == OUTPUT:
            continue
        text = path.read_text(encoding="utf-8")
        is_settings = path == SETTINGS
        for m in DECLARATION.finditer(text):
            name, store, _var, annotation, default = m.groups()
            if name not in keys:
                continue
            kind, value = literal(default, annotation)
            page = None
            if is_settings:
                owner = search.innermost(structs, m.start())
                where = location.get(owner.name) if owner else None
                if where:
                    page = cases.get(where[0])
            found.setdefault(name, []).append({
                "kind": kind, "value": value,
                "store": "global" if store and store.strip() in (".standard", "UserDefaults.standard") else "profile",
                "page": page,
                "where": f"{path.relative_to(SOURCES)}:{text.count(chr(10), 0, m.start()) + 1}",
            })

    problems = []
    lines = []
    for name in sorted(found):
        decls = found[name]
        values = {(d["kind"], d["value"]) for d in decls}
        stores = {d["store"] for d in decls}
        if len(values) > 1:
            problems.append(f"{name}: defaults differ: " + "; ".join(f"{d['value']} ({d['where']})" for d in decls))
        if len(stores) > 1:
            problems.append(f"{name}: stores differ: " + "; ".join(f"{d['store']} ({d['where']})" for d in decls))
        kind, value = sorted(values)[0]
        default = {"bool": f".bool({value})", "int": f".int({value})", "double": f".double({value})",
                   "string": f".text({value})", "expression": ".expression"}[kind]
        pages = sorted({d["page"] for d in decls if d["page"]}, key=order.index)
        pages_text = "[" + ", ".join("." + p for p in pages) + "]"
        store = sorted(stores)[0]
        synced = "true" if name in all_keys else "false"
        lines.append(f"        SettingDefinition(SettingsKey.{name}, {default}, store: .{store}, "
                     f"pages: {pages_text}, inSettingsList: {synced}),")

    text = "\n".join([
        "// Generated by scripts/generate_settings_registry.py from the app's @AppStorage",
        "// declarations. Do not edit by hand: change the declaration, then run the script.",
        "",
        "extension SettingsRegistry {",
        "    /// Every setting the app binds with `@AppStorage`, by `SettingsKey` name.",
        "    static let definitions: [SettingDefinition] = [",
        *lines,
        "    ]",
        "}",
        "",
    ])
    return text, problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="compare only; exit 1 when out of date or inconsistent")
    args = parser.parse_args()
    text, problems = build()
    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)
    if args.check:
        current = OUTPUT.read_text(encoding="utf-8") if OUTPUT.exists() else ""
        if current != text:
            print(f"{OUTPUT.relative_to(ROOT)} is out of date: run {Path(__file__).relative_to(ROOT)}", file=sys.stderr)
            return 1
        return 1 if problems else 0
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(text, encoding="utf-8")
    print(f"{text.count('SettingDefinition(')} settings -> {OUTPUT.relative_to(ROOT)}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
