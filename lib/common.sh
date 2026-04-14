#!/usr/bin/env bash
# Shared helpers — sourced by install.sh and uninstall.sh.

if [[ -t 1 ]]; then
  readonly C_RED=$'\033[31m'
  readonly C_GRN=$'\033[32m'
  readonly C_YEL=$'\033[33m'
  readonly C_BLU=$'\033[34m'
  readonly C_DIM=$'\033[2m'
  readonly C_OFF=$'\033[0m'
else
  readonly C_RED='' C_GRN='' C_YEL='' C_BLU='' C_DIM='' C_OFF=''
fi

log_info()  { printf '%s[info]%s %s\n'  "$C_BLU" "$C_OFF" "$*"; }
log_ok()    { printf '%s[ ok ]%s %s\n'  "$C_GRN" "$C_OFF" "$*"; }
log_warn()  { printf '%s[warn]%s %s\n'  "$C_YEL" "$C_OFF" "$*" >&2; }
log_err()   { printf '%s[fail]%s %s\n'  "$C_RED" "$C_OFF" "$*" >&2; }
log_step()  { printf '\n%s==>%s %s\n'   "$C_BLU" "$C_OFF" "$*"; }
log_dim()   { printf '%s    %s%s\n'     "$C_DIM" "$*" "$C_OFF"; }

die() { log_err "$*"; exit 1; }

confirm() {
  local prompt="${1:-Continue?} [y/N] "
  if [[ "${ASSUME_YES:-0}" == "1" ]]; then
    log_dim "$prompt → auto-yes (--yes)"
    return 0
  fi
  local ans
  read -r -p "$prompt" ans
  [[ "$ans" =~ ^[Yy]$ ]]
}

is_wsl() {
  [[ -n "${WSL_DISTRO_NAME:-}" ]] || \
  [[ -r /proc/sys/kernel/osrelease ]] && grep -qiE '(microsoft|wsl)' /proc/sys/kernel/osrelease 2>/dev/null
}

has_systemd() {
  command -v systemctl &>/dev/null && [[ -d /run/systemd/system ]]
}

has_user_systemd() {
  has_systemd && systemctl --user show-environment &>/dev/null
}

need_cmd() {
  command -v "$1" &>/dev/null || die "missing required command: $1${2:+ ($2)}"
}

render_template() {
  # Replace {{VAR}} tokens from env. Usage: render_template <src> <dst>
  local src="$1" dst="$2"
  [[ -r "$src" ]] || die "template not found: $src"
  mkdir -p "$(dirname "$dst")"
  local content
  content="$(<"$src")"
  # Iterate over exported vars matching TPL_*
  while IFS='=' read -r name _; do
    [[ "$name" =~ ^TPL_ ]] || continue
    local token="{{${name#TPL_}}}"
    local value="${!name}"
    content="${content//"$token"/$value}"
  done < <(env)
  printf '%s' "$content" >"$dst"
}

write_secret() {
  # Writes $2 into $1 with 0600. Parent dir must exist or be creatable.
  local dst="$1" content="$2"
  mkdir -p "$(dirname "$dst")"
  (umask 077 && printf '%s\n' "$content" >"$dst")
  chmod 600 "$dst"
}

backup_file() {
  # If file exists, move aside with .bak.<ts>
  local f="$1"
  [[ -e "$f" ]] || return 0
  local bak="${f}.bak.$(date +%s)"
  cp -a "$f" "$bak"
  log_dim "backed up $f → $bak"
}
