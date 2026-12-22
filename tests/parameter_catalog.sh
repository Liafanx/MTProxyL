#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export INSTALL_DIR=$tmp
for lib in settings_cli selfmask web nft expert_catalog mtdd_expert builder; do
    # shellcheck source=/dev/null
    source "lib/$lib.sh"
done
_parameter_rows | jq -Rc 'split("\t") | if length==4 and .[2]!="" then . else error("invalid parameter") end' > "$tmp/parameters"
{ echo '['; sed '$!s/$/,/' "$tmp/parameters"; echo ']'; } > "$tmp/parameterIndex.json"
_builder_templates > "$tmp/installTemplates.json"
jq -e 'length >= 5 and all(.[]; .id and .fields)' "$tmp/installTemplates.json" >/dev/null
for file in parameterIndex.json installTemplates.json;do
    path="mtproxyl-panel/frontend/src/lib/$file"
    if [[ ${1:-} == --write ]]; then cp "$tmp/$file" "$path"
    else cmp "$tmp/$file" "$path" || { echo 'Выполните bash tests/parameter_catalog.sh --write'; exit 1; }; fi
done
echo "OK parameter catalog $(wc -l < "$tmp/parameters")"
