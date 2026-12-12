#!/bin/sh
set -eu

# Build phase "Generate Language Tables": writes Languages/ into the app bundle
# from NuvioTV/Resources/AppLanguageCatalog.json (see generate_language_tables.py).

catalog="${SRCROOT}/NuvioTV/Resources/AppLanguageCatalog.json"
app_resources="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:-${WRAPPER_NAME:-${PRODUCT_NAME}.app}}"

if ! command -v python3 >/dev/null 2>&1; then
    echo "error: python3 is required to generate the language tables (it ships with Xcode)." >&2
    exit 1
fi

python3 -I "${SRCROOT}/Scripts/generate_language_tables.py" "$catalog" "${app_resources}/Languages"
