#!/usr/bin/env bash
set -euo pipefail

SKILL_NAME="dev-team"
DEFAULT_REPO="WackoPickleRave/t3-dev-team"
REPO="${T3_DEV_TEAM_REPO:-$DEFAULT_REPO}"
REF="${T3_DEV_TEAM_REF:-main}"

PROVIDERS=""
UNINSTALL=0
DRY_RUN=0
FORCE=0

usage() {
  cat <<'EOF'
Install or uninstall the T3 Code /dev-team skill.

Usage:
  ./install.sh [options]
  curl -fsSL https://raw.githubusercontent.com/WackoPickleRave/t3-dev-team/main/install.sh | bash -s -- [options]

Options:
  --providers <list>   Comma-separated providers: gemini, codex, claude, or all
                       Default: gemini,codex (plus claude if ~/.claude exists)
  --ref <branch|tag>   GitHub branch or tag when downloading remotely (default: main)
  --force              Back up and replace an existing non-symlink directory at target
  --dry-run            Print actions without modifying files
  --uninstall          Remove symlinks and ~/.agents/skills/dev-team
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
    --providers)
      if [ "$#" -lt 2 ]; then
        err "--providers requires a value"
        exit 1
      fi
      PROVIDERS="$2"
      shift 2
      ;;
    --providers=*)
      PROVIDERS="${1#*=}"
      shift
      ;;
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

provider_link_path() {
  case "$1" in
    gemini) printf '%s\n' "${HOME}/.gemini/config/skills/${SKILL_NAME}" ;;
    codex) printf '%s\n' "${HOME}/.codex/skills/${SKILL_NAME}" ;;
    claude) printf '%s\n' "${HOME}/.claude/skills/${SKILL_NAME}" ;;
    *)
      err "Unsupported provider '$1' (expected: gemini, codex, claude, or all)"
      exit 1
      ;;
  esac
}

resolve_providers() {
  local raw="$1"
  local list=()
  if [ -z "$raw" ]; then
    list=(gemini codex)
    if [ -d "${HOME}/.claude" ]; then
      list+=(claude)
    fi
  elif [ "$raw" = "all" ]; then
    list=(gemini codex claude)
  else
    local IFS=','
    local item
    for item in $raw; do
      item="${item//[[:space:]]/}"
      [ -z "$item" ] && continue
      if [ "$item" = "all" ]; then
        list=(gemini codex claude)
        break
      fi
      provider_link_path "$item" >/dev/null
      list+=("$item")
    done
  fi

  if [ "${#list[@]}" -eq 0 ]; then
    err "No valid providers selected."
    exit 1
  fi

  # Deduplicate while preserving order
  local seen=""
  local p
  for p in "${list[@]}"; do
    case ",$seen," in
      *,"$p",*) ;;
      *)
        seen="${seen:+${seen},}${p}"
        printf '%s\n' "$p"
        ;;
    esac
  done
}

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
  local p link_path
  while IFS= read -r p; do
    link_path="$(provider_link_path "$p")"
    remove_link_or_dir "$link_path"
  done < <(resolve_providers "${PROVIDERS:-all}")

  if [ -d "$CANONICAL_DIR" ]; then
    run_cmd rm -rf "$CANONICAL_DIR"
    log "Removed skill directory: $CANONICAL_DIR"
  elif [ -L "$CANONICAL_DIR" ]; then
    run_cmd rm "$CANONICAL_DIR"
    log "Removed skill symlink: $CANONICAL_DIR"
  else
    log "Nothing to remove at: $CANONICAL_DIR"
  fi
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

link_provider() {
  local provider="$1"
  local link_path
  link_path="$(provider_link_path "$provider")"
  local parent_dir
  parent_dir="$(dirname "$link_path")"

  run_cmd mkdir -p "$parent_dir"

  if [ -L "$link_path" ]; then
    run_cmd ln -sfn "$CANONICAL_DIR" "$link_path"
  elif [ -e "$link_path" ]; then
    if [ "$FORCE" -eq 1 ]; then
      local backup="${link_path}.bak.$(date +%Y%m%d%H%M%S)"
      log "Backing up existing target: $link_path -> $backup"
      run_cmd mv "$link_path" "$backup"
      run_cmd ln -s "$CANONICAL_DIR" "$link_path"
    else
      err "Existing non-symlink target at $link_path (re-run with --force to back up and replace)"
      exit 1
    fi
  else
    run_cmd ln -s "$CANONICAL_DIR" "$link_path"
  fi

  if [ "$DRY_RUN" -eq 0 ] && [ ! -f "${link_path}/SKILL.md" ]; then
    err "Verification failed for $provider at ${link_path}/SKILL.md"
    exit 1
  fi
  log "Linked ${provider}: ${link_path} -> ${CANONICAL_DIR}"
}

if [ "$UNINSTALL" -eq 1 ]; then
  do_uninstall
  exit 0
fi

install_skill_file

selected_providers=()
while IFS= read -r p; do
  selected_providers+=("$p")
  link_provider "$p"
done < <(resolve_providers "$PROVIDERS")

log ""
log "Installed ${SKILL_NAME} to ${CANONICAL_FILE} (providers: ${selected_providers[*]})."
log "Next: open a new thread in T3 Code (ensure 'Show skills in slash menu' is enabled) and run: /dev-team <task>"
