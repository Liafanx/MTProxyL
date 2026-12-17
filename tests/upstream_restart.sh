#!/bin/bash
set -eu
source "$(dirname "$0")/../lib/upstream.sh"
log_success() { echo "unexpected success" >&2; exit 1; }
log_error() { echo "$*" >&2; }
save_upstreams() { :; }
is_proxy_running() { return 0; }
restart_proxy_container() { return 1; }
UPSTREAMS_FILE=/dev/null
load_upstreams
if upstream_add wan direct; then exit 1; fi
if upstream_toggle wan disable; then exit 1; fi
if upstream_remove wan; then exit 1; fi
UPSTREAM_DEFER_RESTART=true _upstream_restart_if_needed
is_proxy_running() { return 1; }
_upstream_restart_if_needed
echo "OK upstream_restart"
