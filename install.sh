#!/usr/bin/env bash
set -euo pipefail

SKILL_NAME="dev-team"
DEFAULT_REPO="WackoPickleRave/t3-dev-team"
REPO="${T3_DEV_TEAM_REPO:-$DEFAULT_REPO}"
REF="${T3_DEV_TEAM_REF:-main}"
PONYTAIL_REPO_URL="https://github.com/DietrichGebert/ponytail"

UNINSTALL=0
DRY_RUN=0
FORCE=0

usage() {
  cat <<'EOF'
Install or uninstall the T3 Code /dev-team skill (Gemini / Antigravity only).
Also installs the ponytail Antigravity plugin if it is not already installed.

Usage:
  ./install.sh [options]
  curl -fsSL https://raw.githubusercontent.com/WackoPickleRave/t3-dev-team/main/install.sh | bash -s -- [options]

Options:
  --ref <branch|tag>   GitHub branch or tag when downloading remotely (default: main)
  --force              Back up and replace an existing non-symlink directory at target
  --dry-run            Print actions without modifying files
  --uninstall          Remove the Gemini symlink and ~/.agents/skills/dev-team
                       (does not uninstall the ponytail plugin)
  -h, --help           Show this help message
EOF
}

log() {
  printf '%s\n' "$*"
}

err() {
  printf 'Error: %s\n' "$*" >&2
}

run_cmd() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[dry-run]'
    printf ' %q' "$@"
    printf '\n'
    return 0
  fi
  "$@"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --ref)
      if [ "$#" -lt 2 ]; then
        err "--ref requires a value"
        exit 1
      fi
      REF="$2"
      shift 2
      ;;
    --ref=*)
      REF="${1#*=}"
      shift
      ;;
    --uninstall)
      UNINSTALL=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      err "Unknown option: $1"
      usage >&2
      exit 1
      ;;
  esac
done

CANONICAL_DIR="${HOME}/.agents/skills/${SKILL_NAME}"
CANONICAL_FILE="${CANONICAL_DIR}/SKILL.md"
GEMINI_LINK_PATH="${HOME}/.gemini/config/skills/${SKILL_NAME}"
PONYTAIL_PLUGIN_DIR="${HOME}/.gemini/config/plugins/ponytail"

remove_link_or_dir() {
  local target="$1"
  if [ -L "$target" ]; then
    run_cmd rm "$target"
    log "Removed symlink: $target"
  elif [ -e "$target" ]; then
    err "Skipped non-symlink path (remove manually if intended): $target"
  fi
}

do_uninstall() {
  remove_link_or_dir "$GEMINI_LINK_PATH"

  if [ -d "$CANONICAL_DIR" ]; then
    run_cmd rm -rf "$CANONICAL_DIR"
    log "Removed skill directory: $CANONICAL_DIR"
  elif [ -L "$CANONICAL_DIR" ]; then
    run_cmd rm "$CANONICAL_DIR"
    log "Removed skill symlink: $CANONICAL_DIR"
  else
    log "Nothing to remove at: $CANONICAL_DIR"
  fi

  log "Note: ponytail plugin was left installed. To remove it: agy plugin uninstall ponytail"
}

install_skill_file() {
  local local_source=""
  if [ -n "${BASH_SOURCE[0]:-}" ]; then
    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [ -f "${script_dir}/skills/${SKILL_NAME}/SKILL.md" ]; then
      local_source="${script_dir}/skills/${SKILL_NAME}/SKILL.md"
    fi
  fi

  run_cmd mkdir -p "$CANONICAL_DIR"

  if [ -n "$local_source" ]; then
    log "Installing from local file: $local_source"
    run_cmd cp "$local_source" "$CANONICAL_FILE"
  else
    if ! command -v curl >/dev/null 2>&1; then
      err "curl is required for remote installation."
      exit 1
    fi
    local raw_url="https://raw.githubusercontent.com/${REPO}/${REF}/skills/${SKILL_NAME}/SKILL.md"
    log "Downloading skill from: $raw_url"
    if [ "$DRY_RUN" -eq 1 ]; then
      printf '[dry-run] curl -fsSL %q -o %q\n' "$raw_url" "$CANONICAL_FILE"
    else
      local tmp_file
      tmp_file="$(mktemp "${TMPDIR:-/tmp}/dev-team-skill.XXXXXX")"
      trap 'rm -f "$tmp_file"' EXIT
      curl -fsSL "$raw_url" -o "$tmp_file"
      mv "$tmp_file" "$CANONICAL_FILE"
      trap - EXIT
    fi
  fi
}

link_gemini() {
  local parent_dir
  parent_dir="$(dirname "$GEMINI_LINK_PATH")"

  run_cmd mkdir -p "$parent_dir"

  if [ -L "$GEMINI_LINK_PATH" ]; then
    run_cmd ln -sfn "$CANONICAL_DIR" "$GEMINI_LINK_PATH"
  elif [ -e "$GEMINI_LINK_PATH" ]; then
    if [ "$FORCE" -eq 1 ]; then
      local backup="${GEMINI_LINK_PATH}.bak.$(date +%Y%m%d%H%M%S)"
      log "Backing up existing target: $GEMINI_LINK_PATH -> $backup"
      run_cmd mv "$GEMINI_LINK_PATH" "$backup"
      run_cmd ln -s "$CANONICAL_DIR" "$GEMINI_LINK_PATH"
    else
      err "Existing non-symlink target at $GEMINI_LINK_PATH (re-run with --force to back up and replace)"
      exit 1
    fi
  else
    run_cmd ln -s "$CANONICAL_DIR" "$GEMINI_LINK_PATH"
  fi

  if [ "$DRY_RUN" -eq 0 ] && [ ! -f "${GEMINI_LINK_PATH}/SKILL.md" ]; then
    err "Verification failed for gemini at ${GEMINI_LINK_PATH}/SKILL.md"
    exit 1
  fi
  log "Linked gemini: ${GEMINI_LINK_PATH} -> ${CANONICAL_DIR}"
}

is_ponytail_installed() {
  if [ -d "$PONYTAIL_PLUGIN_DIR" ]; then
    return 0
  fi
  if command -v agy >/dev/null 2>&1; then
    if agy plugin list 2>/dev/null | grep -qE '^-[[:space:]]+ponytail([[:space:]]|$)'; then
      return 0
    fi
  fi
  return 1
}

install_ponytail_if_missing() {
  if is_ponytail_installed; then
    log "Ponytail plugin already installed — skipping."
    return 0
  fi

  if ! command -v agy >/dev/null 2>&1; then
    log "Warning: 'agy' CLI not found; install ponytail manually with:"
    log "  agy plugin install ${PONYTAIL_REPO_URL}"
    return 0
  fi

  log "Installing ponytail plugin for Antigravity..."
  run_cmd agy plugin install "$PONYTAIL_REPO_URL"
}

if [ "$UNINSTALL" -eq 1 ]; then
  do_uninstall
  exit 0
fi

install_skill_file
link_gemini
install_ponytail_if_missing

log ""
log "Installed ${SKILL_NAME} to ${CANONICAL_FILE} (Gemini / Antigravity)."
log "Next: open a new thread in T3 Code (ensure 'Show skills in slash menu' is enabled) and run: /dev-team <task>"
