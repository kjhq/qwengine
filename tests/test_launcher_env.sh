#!/usr/bin/env bash
# scripts/qwengine must hand QWENGINE_KV_VMM to the server when it is set, and stay silent when it is not.
# Runs a copy of the launcher in a temporary root with stub systemd, curl and server; needs no GPU or model.
# shellcheck disable=SC2016  # stub bodies expand when the stubs run
set -euo pipefail

LAUNCHER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)/scripts/qwengine"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export STATE="$TMP/state"
mkdir -p "$TMP"/{scripts,bin,build/apps,home/.config/qwengine,model/tokenizer-compat}
cp "$LAUNCHER" "$TMP/scripts/qwengine"
touch "$TMP"/model/{config,generation_config,model.safetensors.index}.json \
  "$TMP"/model/tokenizer-compat/{tokenizer.json,tokenizer_config.json,chat_template.jinja}

stub() { { echo '#!/usr/bin/env bash'; cat; } > "$1"; chmod +x "$1"; }
stub "$TMP/bin/notify-send" <<< 'exit 0'
stub "$TMP/bin/systemctl" <<< '[[ ! -e "$STATE/no-systemd" ]]'
stub "$TMP/bin/systemd-run" <<< 'printf "%s\n" "$@" > "$STATE/args"; touch "$STATE/up"'
stub "$TMP/bin/curl" <<< '[[ -e "$STATE/up" ]] && echo "{\"status\":\"ok\"}"'
# The nohup fallback checks that its process is alive, so the server stays up briefly there.
stub "$TMP/build/apps/qwengine-serve" <<'SERVER'
echo "${QWENGINE_KV_VMM-unset}" > "$STATE/server"
touch "$STATE/up"
if [[ -e "$STATE/no-systemd" ]]; then sleep 2; fi
SERVER

# launch <config text> <command> [NAME=value...]: a fresh run; port 1 keeps a real server out of the way.
launch() {
  local config="$1" command="$2"
  shift 2
  printf '%s\n' "$config" > "$TMP/home/.config/qwengine/env"
  env -u QWENGINE_KV_VMM HOME="$TMP/home" PATH="$TMP/bin:$PATH" HOST=127.0.0.1 PORT=1 \
    QWENGINE_MODEL_DIR="$TMP/model" QWENGINE_START_TIMEOUT=10 "$@" \
    "$TMP/scripts/qwengine" "$command" > "$TMP/out" 2>&1 || { cat "$TMP/out"; exit 1; }
}
reset() { rm -rf "$STATE"; mkdir "$STATE"; }
unit_env() { grep -- '^--setenv=QWENGINE_KV_VMM' "$STATE/args" || echo unset; }
failures=0
expect() {
  if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; failures=$((failures + 1)); fi
}

reset; launch '' start QWENGINE_KV_VMM=0
expect 'start, environment' "$(unit_env)" '--setenv=QWENGINE_KV_VMM=0'
reset; launch 'QWENGINE_KV_VMM=0' start
expect 'start, config file' "$(unit_env)" '--setenv=QWENGINE_KV_VMM=0'
reset; launch 'QWENGINE_KV_VMM=0' start QWENGINE_KV_VMM=1
expect 'start, environment wins' "$(unit_env)" '--setenv=QWENGINE_KV_VMM=1'
reset; launch '' start
expect 'start, unset' "$(unit_env)" unset
reset; launch '' start QWENGINE_KV_VMM=
expect 'start, empty' "$(unit_env)" unset

reset; launch 'QWENGINE_KV_VMM=0' serve
expect 'serve, config file' "$(<"$STATE/server")" 0
reset; launch '' serve
expect 'serve, unset' "$(<"$STATE/server")" unset
reset; touch "$STATE/no-systemd"; launch 'QWENGINE_KV_VMM=0' start
expect 'nohup fallback, config file' "$(<"$STATE/server")" 0

exit $((failures > 0))
