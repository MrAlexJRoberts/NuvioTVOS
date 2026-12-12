#!/usr/bin/env python3
"""Split AppLanguageCatalog.json into one table per language, at build time.

The app reads only English and the language in use (L10nCatalogStore). This
writes, into the built app bundle:

    Languages/index.json          the language tags, sorted
    Languages/lang-<tag>.json     that language's strings

Usage: generate_language_tables.py <AppLanguageCatalog.json> <output folder>

The catalog stays the one file the translation scripts edit. The output folder
is rewritten only when the catalog is newer than the index, so incremental
builds skip the work.
"""
import json
import os
import sys
import tempfile


def file_name(tag: str) -> str:
    safe = "".join(c if c.isalnum() or c == "-" else "_" for c in tag)
    return f"lang-{safe}.json"


def write_json(path: str, value) -> None:
    folder = os.path.dirname(path)
    fd, temp = tempfile.mkstemp(dir=folder, suffix=".tmp")
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        json.dump(value, handle, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
    os.chmod(temp, 0o644)  # mkstemp makes 0600; bundle resources are world-readable
    os.replace(temp, path)


def main(catalog_path: str, output: str) -> int:
    index_path = os.path.join(output, "index.json")
    if os.path.exists(index_path) and os.path.getmtime(index_path) >= os.path.getmtime(catalog_path):
        print(f"Language tables are up to date in {output}")
        return 0

    with open(catalog_path, encoding="utf-8") as handle:
        catalog = json.load(handle)
    if not isinstance(catalog, dict) or "en" not in catalog:
        print(f"error: {catalog_path} has no English table", file=sys.stderr)
        return 1

    os.makedirs(output, exist_ok=True)
    expected = {file_name(tag) for tag in catalog} | {"index.json"}
    for existing in os.listdir(output):
        if existing.endswith(".json") and existing not in expected:
            os.remove(os.path.join(output, existing))

    for tag, table in catalog.items():
        if not isinstance(table, dict) or not all(isinstance(v, str) for v in table.values()):
            print(f"error: language {tag!r} is not a table of strings", file=sys.stderr)
            return 1
        write_json(os.path.join(output, file_name(tag)), table)
    # The index goes last: a half-written folder never looks complete.
    write_json(index_path, sorted(catalog))
    print(f"Wrote {len(catalog)} language tables to {output}")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
