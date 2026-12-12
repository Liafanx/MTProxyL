#!/bin/bash
# Нумерация WEB зависит от режима и возможностей бинарника.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/lib/tui_web.sh"
CYAN='' DIM='' NC='' YELLOW='' GREEN=''
clear_screen(){ :; }
draw_header(){ :; }
load_secrets(){ :; }
web_status_print(){ :; }
_web_target_foreign_shown(){ return 1; }
web_is_reanimator(){ [ "$role" = target ]; }
web_is_enabled(){ [ "$mode" != off ]; }
web_can_disable(){ [ "$mode" != only ]; }
mtproto_is_enabled(){ [ "$mode" != only ]; }
web_is_mtdd(){ [ "$engine" = mtdd ]; }
mtdd_mgr_active(){ web_is_mtdd && ! web_is_reanimator; }
mtdd_supports(){ [[ "$features" == *"$1"* ]]; }
mtdd_web_direct_requested(){ return 1; }
web_frontend_has_haproxy(){ return 1; }
web_dns_check_disabled(){ return 1; }
front_is(){ return 0; }
tui_section(){ :; }
proxy_transport_mode_title(){ :; }
web_carriers_chain(){ :; }
web_frontend_title(){ :; }
web_domain(){ :; }
front_title(){ :; }
nginx_custom_status_line(){ :; }
read_choice(){ local reply; read -r reply || echo 0; echo "$reply"; }
press_any_key(){ :; }
web_links_print(){ echo LINKS; }
mtdd_web_direct_command(){ echo DIRECT; }
mtdd_transport_command(){ echo "SELECTED $1"; }
read_line(){ printf -v "$1" off; }
for engine in mtdd telemt; do
    for role in manager target; do
        for mode in off combined only; do
            for features in none http2 webrtc http2,webrtc; do
                menu=$(tui_web_menu <<<0)
                nums=$(sed -n 's/^  \[\([0-9]*\)\].*/\1/p' <<<"$menu")
                count=$(wc -l <<<"$nums")
                [ "$nums" = "$(seq 1 $((count-1)); echo 0)" ] || exit 1
                check_item() {
                    local key out
                    key=$(awk -F'[][]' -v label="$1" 'index($0,label){print $2}' <<<"$menu")
                    [ -n "$key" ] || return 1
                    out=$(printf '%s\n0\n' "$key" | tui_web_menu)
                    grep -Fxq "$2" <<<"$out"
                }
                check_item 'Ссылки tg' LINKS
                if mtdd_mgr_active; then check_item 'Прямой WEB' DIRECT; fi
                if web_is_mtdd && mtdd_supports http2; then check_item 'HTTP/2' 'SELECTED http2'; fi
                if web_is_mtdd && mtdd_supports webrtc; then check_item 'WebRTC' 'SELECTED webrtc'; fi
            done
        done
    done
done
echo 'OK WEB menu'
