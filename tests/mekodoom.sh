#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
INSTALL_DIR="$tmp"; CONFIG_DIR="$tmp/config"; SETTINGS_FILE="$tmp/settings.conf"; VERSION=test
for lib in colors utils settings install selfmask web install_args; do
    # shellcheck source=/dev/null
    source "$repo/lib/$lib.sh" || true
done

_mktemp() { mktemp "${1:-$tmp}/.tmp.XXXXXX"; }
read_choice() { echo 7; }
installer_pick_web_site >/dev/null
[[ $SELFMASK_SITE_SOURCE == mekodoom ]]
_validate_selfmask_template mekodoom
[[ $(_selfmask_template_label mekodoom) == MEKODOOM* ]]
WEB_FP_SEED=0123456789abcdef
WEB_DECOY_MODE=static_directory
[[ $(web_csp_policy) == *"script-src 'self' 'wasm-unsafe-eval'"* ]]
[[ $(SELFMASK_SITE_SOURCE=stub web_csp_policy) != *wasm-unsafe-eval* ]]
[[ $(WEB_DECOY_MODE=empty web_csp_policy) != *wasm-unsafe-eval* ]]

_install_args_parse --mode manager --web yes --web-domain web.example.org --web-decoy mekodoom
_install_args_validate
draw_header() { :; }
web_enable() { [[ "$WEB_DECOY_MODE" == mekodoom ]]; }
SELFMASK_ENABLED=true
SELFMASK_SITE_SOURCE=mekorunner
_install_args_web >/dev/null
[[ $(web_decoy_source) == mekodoom && $(web_effective_decoy_dir) == "$tmp/web-mekodoom" ]]
[[ $(web_csp_policy) == *"script-src 'self' 'wasm-unsafe-eval'"* ]]
[[ $(_web_decoy_toml) == *"directory = \"$tmp/web-mekodoom\""* ]]
[[ $SELFMASK_SITE_SOURCE == mekorunner ]]
WEB_DECOY_MODE=static_directory
SELFMASK_SITE_SOURCE=mekodoom

for asset in "$repo"/templates_html/mekodoom/*; do
    hash=$(sha256sum "$asset" | cut -d' ' -f1)
    grep -qF "$hash ${asset##*/} " "$repo/lib/selfmask.sh"
done
SELFMASK_SITE_DIR="$tmp/site"
mkdir "$SELFMASK_SITE_DIR"
echo previous > "$SELFMASK_SITE_DIR/index.html"
mkdir "$tmp/invalid"
echo invalid > "$tmp/invalid/index.html"
ln -s invalid "$tmp/mekodoom"
echo previous > "$SELFMASK_SITE_DIR/mtproxyl-decoy.js"
if GITHUB_RAW=file://"$tmp" _selfmask_deploy_site >/dev/null 2>&1; then exit 1; fi
grep -qx previous "$SELFMASK_SITE_DIR/mtproxyl-decoy.js"
if _selfmask_deploy_mekodoom "file://$tmp" >/dev/null 2>&1; then exit 1; fi
grep -qx previous "$SELFMASK_SITE_DIR/index.html"
[[ ! -e $SELFMASK_SITE_DIR/meko-v1 ]]

if [[ ${MEKODOOM_LIVE:-0} == 1 ]]; then
    GITHUB_RAW="file://$repo"
    _selfmask_deploy_site
    [[ ! -e "$SELFMASK_SITE_DIR/mtproxyl-decoy.js" ]]
    selfmask_prepare_web_decoy
    cmp "$repo/templates_html/mekodoom/index.html" "$SELFMASK_SITE_DIR/index.html"
    cat "$SELFMASK_SITE_DIR"/meko-v1/part?? | gzip -dc > "$tmp/phase1"
    [[ $(wc -c < "$tmp/phase1") == 31226013 ]]
    for file in FREEDOOM-COPYING.txt GPL.txt dwasm.tar.gz engine.patch index.js; do
        [[ -s "$SELFMASK_SITE_DIR/meko-v1/$file" ]]
    done
    SELFMASK_SITE_SOURCE=stub
    _selfmask_deploy_site
    [[ ! -e $SELFMASK_SITE_DIR/meko-v1 ]]
    ! grep -q 'meko-v1' "$SELFMASK_SITE_DIR/index.html"
    WEB_DECOY_MODE=mekodoom
    cp "$SELFMASK_SITE_DIR/index.html" "$tmp/original.html"
    _web_prepare_mekodoom
    [[ -s $(web_decoy_dir)/meko-v1/part15 && $SELFMASK_SITE_SOURCE == stub ]]
    GITHUB_RAW="file://$tmp/invalid" _web_prepare_mekodoom
    cmp "$tmp/original.html" "$SELFMASK_SITE_DIR/index.html"
fi
echo 'OK mekodoom'
