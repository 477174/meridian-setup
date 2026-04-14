#!/usr/bin/env bash
# ==============================================================================
# Meridian Setup — one-click installer
# ==============================================================================
# Installs and configures Meridian as a transparent Claude Max bridge for
# OpenCode. Designed for Linux and WSL2 (Windows Subsystem for Linux).
#
# Usage:
#   ./install.sh [--yes] [--port N] [--skip-systemd] [--skip-plugin]
#
# Flags:
#   --yes           Non-interactive (assume yes to prompts).
#   --port N        Meridian HTTP port (default: 3456).
#   --skip-systemd  Don't install/start the user systemd service.
#   --skip-plugin   Don't register the OpenCode plugin in opencode.json.
#   --dry-run       Print actions without executing them.
#
# What it does:
#   1. Verifies prerequisites (node, npm, curl, openssl, jq, claude CLI).
#   2. Detects WSL and checks systemd availability.
#   3. Installs @rynfar/meridian globally via npm.
#   4. Generates a 256-bit API key (~/.config/meridian-api-key.txt, 0600).
#   5. Writes meridian.env, profiles.json, sdk-features.json, settings.json.
#   6. Installs the systemd user service (loopback-bound, hardened).
#   7. Enables user lingering so the service persists after logout.
#   8. Installs the ~/bin/opencode wrapper.
#   9. Copies and registers the OpenCode plugin.
#  10. Runs a health check.
# ==============================================================================

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

# --- Defaults -----------------------------------------------------------------
ASSUME_YES=0
DRY_RUN=0
SKIP_SYSTEMD=0
SKIP_PLUGIN=0
MERIDIAN_PORT=3456
MERIDIAN_PKG="@rynfar/meridian"

# --- Arg parse ----------------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes|-y)       ASSUME_YES=1 ;;
    --dry-run)      DRY_RUN=1 ;;
    --skip-systemd) SKIP_SYSTEMD=1 ;;
    --skip-plugin)  SKIP_PLUGIN=1 ;;
    --port)         shift; MERIDIAN_PORT="$1" ;;
    --port=*)       MERIDIAN_PORT="${1#*=}" ;;
    -h|--help)      sed -n '2,30p' "$0"; exit 0 ;;
    *)              die "unknown argument: $1 (try --help)" ;;
  esac
  shift
done

export ASSUME_YES

if [[ $DRY_RUN -eq 1 ]]; then
  log_warn "dry-run mode — no changes will be made"
fi

run() {
  if [[ $DRY_RUN -eq 1 ]]; then
    log_dim "would run: $*"
    return 0
  fi
  "$@"
}

# --- Paths --------------------------------------------------------------------
readonly CONFIG_DIR="${HOME}/.config/meridian"
readonly DATA_DIR="${HOME}/.local/share/meridian"
readonly ENV_FILE="${HOME}/.config/meridian.env"
readonly KEY_FILE="${HOME}/.config/meridian-api-key.txt"
readonly SYSTEMD_DIR="${HOME}/.config/systemd/user"
readonly WRAPPER_PATH="${HOME}/bin/opencode"
readonly CLAUDE_DIR="${HOME}/.claude"
readonly OPENCODE_CONFIG="${HOME}/.config/opencode/opencode.json"
readonly OPENCODE_PLUGIN_DIR="${HOME}/.config/opencode/plugin"
readonly OPENCODE_PLUGIN_PATH="${OPENCODE_PLUGIN_DIR}/meridian.ts"

# ==============================================================================
# Stages
# ==============================================================================

stage_banner() {
  cat <<'EOF'

  ┌─────────────────────────────────────────────────────────┐
  │  Meridian Setup — Claude Max bridge for OpenCode        │
  │  Linux / WSL2                                           │
  └─────────────────────────────────────────────────────────┘

EOF
}

stage_prereqs() {
  log_step "Checking prerequisites"

  need_cmd curl     "install with: sudo apt install curl"
  need_cmd openssl  "install with: sudo apt install openssl"
  need_cmd jq       "install with: sudo apt install jq"
  need_cmd node     "install Node.js 20+ (nvm / mise / system package)"
  need_cmd npm      "ships with Node.js"

  local node_major
  node_major="$(node -p 'process.versions.node.split(".")[0]')"
  if (( node_major < 20 )); then
    die "Node.js 20+ required (found v${node_major})"
  fi
  log_ok "node $(node -v)"

  if ! command -v claude &>/dev/null; then
    log_warn "'claude' CLI not found on PATH."
    log_dim "Meridian delegates to the official Claude Code CLI and needs"
    log_dim "credentials at ~/.claude/.credentials.json. Install it first:"
    log_dim "  https://docs.claude.com/en/docs/claude-code/setup"
    if ! confirm "Continue anyway?"; then
      die "aborted — install claude CLI and re-run"
    fi
  else
    log_ok "claude CLI $(claude --version 2>/dev/null | head -1 || echo present)"

    # Verify minimum version for --thinking support (required by agent SDK)
    local claude_ver
    claude_ver="$(claude --version 2>/dev/null | grep -oP '[\d.]+' | head -1)"
    if [[ -n "$claude_ver" ]] && [[ "$(printf '%s\n' "2.1.107" "$claude_ver" | sort -V | head -1)" != "2.1.107" ]]; then
      log_warn "claude CLI v${claude_ver} is too old (need >= 2.1.107 for --thinking)"
      log_info "upgrading: npm update -g @anthropic-ai/claude-code"
      run npm update -g @anthropic-ai/claude-code
      log_ok "claude CLI upgraded to $(claude --version 2>/dev/null | head -1 || echo unknown)"
    fi
  fi

  if [[ ! -r "${CLAUDE_DIR}/.credentials.json" ]]; then
    log_warn "~/.claude/.credentials.json not found."
    log_dim "Run 'claude' at least once and complete login before starting Meridian."
    if ! confirm "Continue anyway?"; then
      die "aborted — log into Claude and re-run"
    fi
  else
    log_ok "Claude credentials present"
  fi
}

stage_wsl_check() {
  log_step "Environment detection"

  if is_wsl; then
    log_ok "WSL detected ($(grep -oE 'WSL[0-9]?' /proc/sys/kernel/osrelease 2>/dev/null || echo WSL))"
    if ! has_systemd; then
      log_warn "systemd is not running in this WSL distro."
      cat <<'EOF'

      To enable systemd in WSL2 (one-time, requires Windows-side action):

        1. From PowerShell, edit /etc/wsl.conf inside the distro:

           sudo tee /etc/wsl.conf <<'CONF'
           [boot]
           systemd=true
           CONF

        2. Shut down WSL from Windows PowerShell:

           wsl --shutdown

        3. Start a new WSL session — systemd will be active.

      Without systemd, Meridian can still be started manually but will not
      auto-start on login. Pass --skip-systemd to proceed without it.

EOF
      if [[ $SKIP_SYSTEMD -eq 0 ]]; then
        if ! confirm "Skip systemd install and continue in manual mode?"; then
          die "aborted — enable systemd in WSL and re-run"
        fi
        SKIP_SYSTEMD=1
      fi
    else
      log_ok "systemd is active"
    fi
  else
    log_ok "native Linux ($(uname -r))"
    has_systemd || log_warn "systemd not available — will skip service install"
    has_systemd || SKIP_SYSTEMD=1
  fi
}

stage_install_meridian() {
  log_step "Installing ${MERIDIAN_PKG}"

  if npm ls -g "$MERIDIAN_PKG" --depth=0 &>/dev/null; then
    local installed_version
    installed_version="$(npm ls -g "$MERIDIAN_PKG" --depth=0 --json 2>/dev/null | jq -r ".dependencies[\"${MERIDIAN_PKG}\"].version" 2>/dev/null || echo unknown)"
    log_ok "already installed (v${installed_version})"
  else
    log_info "running: npm install -g ${MERIDIAN_PKG}"
    run npm install -g "$MERIDIAN_PKG"
    log_ok "installed"
  fi

  # Resolve Node + Meridian CLI paths for the systemd unit.
  NODE_BIN="$(command -v node)"
  local npm_prefix
  npm_prefix="$(npm config get prefix)"
  MERIDIAN_CLI="${npm_prefix}/lib/node_modules/${MERIDIAN_PKG}/dist/cli.js"
  if [[ ! -f "$MERIDIAN_CLI" ]] && [[ $DRY_RUN -eq 0 ]]; then
    die "meridian CLI not found at expected path: $MERIDIAN_CLI"
  fi
  log_dim "node      = $NODE_BIN"
  log_dim "meridian  = $MERIDIAN_CLI"
}

stage_keys_and_configs() {
  log_step "Generating API key and writing configs"

  run mkdir -p "$CONFIG_DIR" "$DATA_DIR" "${HOME}/.config/opencode" "${HOME}/.cache/meridian"

  # --- API key (256-bit hex) ---
  if [[ -s "$KEY_FILE" ]]; then
    log_ok "API key already exists at $KEY_FILE"
    API_KEY="$(<"$KEY_FILE")"
  else
    API_KEY="$(openssl rand -hex 32)"
    if [[ $DRY_RUN -eq 0 ]]; then
      write_secret "$KEY_FILE" "$API_KEY"
    fi
    log_ok "generated 256-bit API key → $KEY_FILE (0600)"
  fi

  # --- meridian.env ---
  if [[ $DRY_RUN -eq 0 ]]; then
    backup_file "$ENV_FILE"
    write_secret "$ENV_FILE" "MERIDIAN_API_KEY=${API_KEY}"
  fi
  log_ok "wrote $ENV_FILE (0600)"

  # --- profiles.json ---
  export TPL_CLAUDE_CONFIG_DIR="$CLAUDE_DIR"
  if [[ $DRY_RUN -eq 0 ]]; then
    backup_file "${CONFIG_DIR}/profiles.json"
    render_template "${SCRIPT_DIR}/templates/profiles.json.in" "${CONFIG_DIR}/profiles.json"
  fi
  log_ok "wrote ${CONFIG_DIR}/profiles.json"

  # --- sdk-features.json (OpenCode = thin bridge mode) ---
  if [[ $DRY_RUN -eq 0 ]]; then
    backup_file "${CONFIG_DIR}/sdk-features.json"
    cp "${SCRIPT_DIR}/templates/sdk-features.json" "${CONFIG_DIR}/sdk-features.json"
  fi
  log_ok "wrote ${CONFIG_DIR}/sdk-features.json"

  # --- settings.json ---
  if [[ $DRY_RUN -eq 0 ]]; then
    backup_file "${CONFIG_DIR}/settings.json"
    cp "${SCRIPT_DIR}/templates/settings.json" "${CONFIG_DIR}/settings.json"
  fi
  log_ok "wrote ${CONFIG_DIR}/settings.json"
}

stage_systemd() {
  if [[ $SKIP_SYSTEMD -eq 1 ]]; then
    log_step "Skipping systemd service (per flag / environment)"
    return 0
  fi
  log_step "Installing systemd user service"

  run mkdir -p "$SYSTEMD_DIR"

  export TPL_NODE_BIN="$NODE_BIN"
  export TPL_MERIDIAN_CLI="$MERIDIAN_CLI"
  export TPL_MERIDIAN_PORT="$MERIDIAN_PORT"
  export TPL_NODE_BIN_DIR="$(dirname "$NODE_BIN")"

  # WSL2 can't handle full systemd sandboxing — use relaxed hardening
  if is_wsl; then
    export TPL_HARDENING="# WSL2: relaxed — full sandboxing causes namespace/mount failures
NoNewPrivileges=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6"
  else
    export TPL_HARDENING="NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=read-only
ReadWritePaths=%h/.claude %h/.config/meridian %h/.local/share/meridian %h/.config/opencode %h/.cache/meridian
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictNamespaces=true
RestrictRealtime=true
LockPersonality=true
MemoryDenyWriteExecute=false
SystemCallArchitectures=native
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6"
  fi

  local unit="${SYSTEMD_DIR}/meridian.service"
  if [[ $DRY_RUN -eq 0 ]]; then
    backup_file "$unit"
    render_template "${SCRIPT_DIR}/templates/meridian.service.in" "$unit"
    systemctl --user daemon-reload
    systemctl --user enable meridian.service
    systemctl --user restart meridian.service
  fi
  log_ok "installed ${unit}"

  # Enable linger so the service stays up after logout (harmless if already on).
  if command -v loginctl &>/dev/null; then
    if ! loginctl show-user "$USER" 2>/dev/null | grep -q 'Linger=yes'; then
      log_info "enabling user lingering (requires sudo)"
      run sudo loginctl enable-linger "$USER" || log_warn "could not enable linger — service will stop on logout"
    else
      log_ok "user lingering already enabled"
    fi
  fi
}

stage_wrapper() {
  log_step "Installing opencode wrapper at ${WRAPPER_PATH}"

  run mkdir -p "$(dirname "$WRAPPER_PATH")"
  if [[ $DRY_RUN -eq 0 ]]; then
    backup_file "$WRAPPER_PATH"
    install -m 0755 "${SCRIPT_DIR}/templates/opencode-wrapper.sh" "$WRAPPER_PATH"
  fi
  log_ok "wrapper installed"

  # PATH sanity: ensure ~/bin precedes any other opencode location.
  case ":$PATH:" in
    *":${HOME}/bin:"*) log_ok "~/bin is on PATH" ;;
    *)
      log_warn "~/bin is NOT on PATH — add this to ~/.bashrc / ~/.zshrc:"
      log_dim '  export PATH="$HOME/bin:$PATH"'
      ;;
  esac

  local first_on_path
  first_on_path="$(command -v opencode 2>/dev/null || true)"
  if [[ -n "$first_on_path" && "$first_on_path" != "$WRAPPER_PATH" ]]; then
    log_warn "'opencode' on PATH resolves to $first_on_path, not the wrapper"
    log_dim "make sure ~/bin comes first, or symlink the wrapper into a higher-priority dir"
  fi
}

stage_opencode_plugin() {
  if [[ $SKIP_PLUGIN -eq 1 ]]; then
    log_step "Skipping OpenCode plugin registration (per flag)"
    return 0
  fi
  log_step "Registering OpenCode plugin"

  run mkdir -p "$OPENCODE_PLUGIN_DIR"
  if [[ $DRY_RUN -eq 0 ]]; then
    install -m 0644 "${SCRIPT_DIR}/plugin/meridian.ts" "$OPENCODE_PLUGIN_PATH"
  fi
  log_ok "plugin copied to $OPENCODE_PLUGIN_PATH"

  if [[ ! -f "$OPENCODE_CONFIG" ]]; then
    if [[ $DRY_RUN -eq 0 ]]; then
      mkdir -p "$(dirname "$OPENCODE_CONFIG")"
      jq -n --arg p "$OPENCODE_PLUGIN_PATH" \
        '{"$schema":"https://opencode.ai/config.json","plugin":[$p]}' \
        >"$OPENCODE_CONFIG"
    fi
    log_ok "created $OPENCODE_CONFIG with plugin entry"
    return 0
  fi

  # Idempotent add: only insert if not already present.
  if jq -e --arg p "$OPENCODE_PLUGIN_PATH" '(.plugin // []) | index($p)' \
       "$OPENCODE_CONFIG" >/dev/null 2>&1; then
    log_ok "plugin already registered in opencode.json"
    return 0
  fi

  if [[ $DRY_RUN -eq 0 ]]; then
    backup_file "$OPENCODE_CONFIG"
    local tmp
    tmp="$(mktemp)"
    jq --arg p "$OPENCODE_PLUGIN_PATH" \
       '.plugin = ((.plugin // []) + [$p] | unique)' \
       "$OPENCODE_CONFIG" >"$tmp"
    mv "$tmp" "$OPENCODE_CONFIG"
  fi
  log_ok "added plugin entry to $OPENCODE_CONFIG"
}

stage_healthcheck() {
  log_step "Health check"

  if [[ $SKIP_SYSTEMD -eq 1 ]]; then
    log_dim "systemd skipped — start Meridian manually to verify:"
    log_dim "  MERIDIAN_API_KEY=\$(cat ${KEY_FILE}) ${NODE_BIN} ${MERIDIAN_CLI} &"
    return 0
  fi

  local url="http://127.0.0.1:${MERIDIAN_PORT}/health"
  local attempts=0
  local ok=0
  while (( attempts < 10 )); do
    if curl -sf --max-time 2 -H "x-api-key: ${API_KEY}" "$url" >/dev/null 2>&1; then
      ok=1
      break
    fi
    sleep 0.5
    (( attempts++ )) || true
  done

  if (( ok == 1 )); then
    log_ok "Meridian is responding on $url"
  else
    log_err "Meridian did not respond within 5s"
    log_dim "inspect logs: journalctl --user -u meridian.service -n 50 --no-pager"
    log_dim "or:           tail -n 50 ${DATA_DIR}/meridian.log"
    return 1
  fi
}

stage_summary() {
  cat <<EOF

${C_GRN}✔ Meridian setup complete${C_OFF}

  config:    ${CONFIG_DIR}
  env:       ${ENV_FILE}
  key file:  ${KEY_FILE}
  wrapper:   ${WRAPPER_PATH}
  plugin:    ${OPENCODE_PLUGIN_PATH}

Next steps:
  1. Make sure ~/bin is at the front of PATH.
  2. Run \`opencode\` — the wrapper will route through Meridian transparently.
  3. Check status anytime with:
       systemctl --user status meridian.service
       curl -H "x-api-key: \$(cat ${KEY_FILE})" http://127.0.0.1:${MERIDIAN_PORT}/health

  Troubleshooting: docs/TROUBLESHOOTING.md
  WSL notes:       docs/WSL.md

EOF
}

# ==============================================================================
# Main
# ==============================================================================

main() {
  stage_banner
  stage_prereqs
  stage_wsl_check
  stage_install_meridian
  stage_keys_and_configs
  stage_systemd
  stage_wrapper
  stage_opencode_plugin
  stage_healthcheck || log_warn "health check failed — see logs above"
  stage_summary
}

main "$@"
