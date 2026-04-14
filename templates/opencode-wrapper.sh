#!/usr/bin/env bash
# ==============================================================================
# opencode wrapper — transparent routing via Meridian (Claude Max bridge)
# ==============================================================================
# Injects ANTHROPIC_BASE_URL and ANTHROPIC_API_KEY before exec'ing the real
# opencode binary. Auto-starts Meridian on demand. Falls back to direct OAuth
# if Meridian is unreachable (so the command never fully breaks).
#
# Install path: ~/bin/opencode
# Real binary:  searched dynamically — see candidates below.
# ==============================================================================

set -euo pipefail

readonly MERIDIAN_PORT="${MERIDIAN_PORT:-3456}"
readonly MERIDIAN_URL="http://127.0.0.1:${MERIDIAN_PORT}"
readonly API_KEY_FILE="${HOME}/.config/meridian-api-key.txt"
readonly LOG_FILE="${HOME}/.local/share/meridian/opencode-wrapper.log"

# --- Locate the real opencode binary -----------------------------------------
# Skip ourselves. Prefer ~/.opencode/bin, then scan PATH for a non-wrapper.
find_real_opencode() {
  local self_resolved candidate
  self_resolved="$(readlink -f "$0" 2>/dev/null || echo "$0")"

  local fixed=(
    "${HOME}/.opencode/bin/opencode"
    "${HOME}/.local/share/mise/shims/opencode"
    "/usr/local/bin/opencode"
    "/usr/bin/opencode"
  )
  for candidate in "${fixed[@]}"; do
    [[ -x "$candidate" ]] || continue
    [[ "$(readlink -f "$candidate" 2>/dev/null || echo "$candidate")" == "$self_resolved" ]] && continue
    printf '%s\n' "$candidate"
    return 0
  done

  # Last resort: scan PATH
  local IFS=:
  for dir in $PATH; do
    candidate="$dir/opencode"
    [[ -x "$candidate" ]] || continue
    [[ "$(readlink -f "$candidate" 2>/dev/null || echo "$candidate")" == "$self_resolved" ]] && continue
    printf '%s\n' "$candidate"
    return 0
  done
  return 1
}

REAL_OPENCODE="$(find_real_opencode || true)"
if [[ -z "$REAL_OPENCODE" ]]; then
  echo "error: real opencode binary not found. Install opencode first." >&2
  echo "       Tried ~/.opencode/bin/opencode and \$PATH scan." >&2
  exit 127
fi

# --- Load Meridian API key ----------------------------------------------------
MERIDIAN_KEY=""
if [[ -r "$API_KEY_FILE" ]]; then
  MERIDIAN_KEY="$(<"$API_KEY_FILE")"
fi

# --- Ensure Meridian is running (best-effort) --------------------------------
if command -v systemctl &>/dev/null && systemctl --user show-environment &>/dev/null; then
  if ! systemctl --user is-active --quiet meridian.service 2>/dev/null; then
    systemctl --user start meridian.service 2>/dev/null || true
    for _ in 1 2 3 4 5; do
      sleep 0.3
      systemctl --user is-active --quiet meridian.service 2>/dev/null && break
    done
  fi
fi

# --- Health check -------------------------------------------------------------
meridian_up=0
if [[ -n "$MERIDIAN_KEY" ]] && command -v curl &>/dev/null; then
  if curl -sf --max-time 2 -H "x-api-key: ${MERIDIAN_KEY}" "${MERIDIAN_URL}/health" >/dev/null 2>&1; then
    meridian_up=1
  fi
fi

log() {
  mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
  printf '[%s] %s\n' "$(date -Iseconds)" "$*" >>"$LOG_FILE" 2>/dev/null || true
}

if [[ $meridian_up -eq 1 ]]; then
  log "routing through Meridian: $MERIDIAN_URL"
  export ANTHROPIC_BASE_URL="$MERIDIAN_URL"
  export ANTHROPIC_API_KEY="$MERIDIAN_KEY"
  export MERIDIAN_CLIENT="opencode-wrapper"
else
  log "Meridian unreachable — falling back to direct OAuth"
  if [[ -t 2 ]]; then
    printf '\033[33m⚠ Meridian unreachable — running opencode in direct mode\033[0m\n' >&2
  fi
  unset ANTHROPIC_BASE_URL ANTHROPIC_API_KEY
fi

exec "$REAL_OPENCODE" "$@"
