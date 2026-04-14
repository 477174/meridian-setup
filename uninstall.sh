#!/usr/bin/env bash
# Meridian Setup — uninstaller
# Removes everything install.sh created. Leaves ~/.claude untouched.

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

ASSUME_YES=0
KEEP_PKG=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes|-y)   ASSUME_YES=1 ;;
    --keep-pkg) KEEP_PKG=1 ;;
    -h|--help)
      echo "usage: $0 [--yes] [--keep-pkg]"
      echo "  --yes       non-interactive"
      echo "  --keep-pkg  don't uninstall @rynfar/meridian npm package"
      exit 0
      ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done
export ASSUME_YES

log_warn "This will remove the Meridian service, configs, wrapper, and plugin."
confirm "Proceed?" || { log_info "aborted"; exit 0; }

# --- Stop and disable service ---
if command -v systemctl &>/dev/null && systemctl --user show-environment &>/dev/null; then
  if systemctl --user is-active --quiet meridian.service 2>/dev/null; then
    log_info "stopping meridian.service"
    systemctl --user stop meridian.service || true
  fi
  if systemctl --user is-enabled --quiet meridian.service 2>/dev/null; then
    systemctl --user disable meridian.service || true
  fi
  rm -f "${HOME}/.config/systemd/user/meridian.service"
  systemctl --user daemon-reload || true
  log_ok "systemd service removed"
fi

# --- Remove wrapper ---
if [[ -f "${HOME}/bin/opencode" ]]; then
  rm -f "${HOME}/bin/opencode"
  log_ok "removed ~/bin/opencode wrapper"
fi

# --- Remove plugin registration from opencode.json ---
readonly OPENCODE_CONFIG="${HOME}/.config/opencode/opencode.json"
readonly OPENCODE_PLUGIN_PATH="${HOME}/.config/opencode/plugin/meridian.ts"
if [[ -f "$OPENCODE_CONFIG" ]] && command -v jq &>/dev/null; then
  if jq -e --arg p "$OPENCODE_PLUGIN_PATH" '(.plugin // []) | index($p)' \
       "$OPENCODE_CONFIG" >/dev/null 2>&1; then
    tmp="$(mktemp)"
    jq --arg p "$OPENCODE_PLUGIN_PATH" \
       '.plugin = ((.plugin // []) - [$p])' \
       "$OPENCODE_CONFIG" >"$tmp"
    mv "$tmp" "$OPENCODE_CONFIG"
    log_ok "removed plugin entry from opencode.json"
  fi
fi
rm -f "$OPENCODE_PLUGIN_PATH"

# --- Remove configs and secrets ---
rm -f "${HOME}/.config/meridian.env"
rm -f "${HOME}/.config/meridian-api-key.txt"
rm -rf "${HOME}/.config/meridian"
log_ok "removed configs and secrets"

# --- Runtime data (logs, telemetry) — ask separately ---
if [[ -d "${HOME}/.local/share/meridian" ]]; then
  if confirm "Delete runtime data (logs, telemetry db)?"; then
    rm -rf "${HOME}/.local/share/meridian"
    log_ok "removed runtime data"
  fi
fi

# --- Uninstall npm package ---
if [[ $KEEP_PKG -eq 0 ]] && command -v npm &>/dev/null; then
  if npm ls -g @rynfar/meridian --depth=0 &>/dev/null; then
    if confirm "Uninstall @rynfar/meridian npm package?"; then
      npm uninstall -g @rynfar/meridian
      log_ok "npm package removed"
    fi
  fi
fi

log_ok "uninstall complete"
