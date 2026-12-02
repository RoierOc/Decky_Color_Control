#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
plugin=$repo/plugin
bundle=$plugin/dist/index.js
archive=$repo/dist/legion-color-control.zip

cmp "$repo/src/color_settings.py" "$plugin/py_modules/color_settings.py" || {
    echo "Packaged color_settings.py differs from canonical source" >&2
    exit 1
}
if [[ ! -s $bundle ]] || [[ $plugin/package.json -nt $bundle ]] || [[ $plugin/rollup.config.js -nt $bundle ]] ||
    [[ $plugin/tsconfig.json -nt $bundle ]] ||
    find "$plugin/src" -type f -newer "$bundle" -print -quit | read -r _; then
    npm --prefix "$plugin" run build
fi
for file in plugin.json package.json main.py py_modules/color_settings.py dist/index.js; do
    [[ -s $plugin/$file ]] || { echo "Missing plugin file: $file" >&2; exit 1; }
done
mkdir -p "$(dirname "$archive")"
python3 - "$plugin" "$archive" <<'PY'
from pathlib import Path
from sys import argv
from zipfile import ZIP_DEFLATED, ZipFile

plugin, archive = Path(argv[1]), Path(argv[2])
files = ("plugin.json", "package.json", "main.py", "py_modules/color_settings.py", "dist/index.js")
with ZipFile(archive, "w", ZIP_DEFLATED) as zip_file:
    for name in files:
        zip_file.write(plugin / name, f"legion-color-control/{name}")
print(archive)
PY
