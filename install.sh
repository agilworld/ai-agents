#!/usr/bin/env bash
# Install the "Ostype" multi-agent Claude Code workflow (Linux/WSL).
#
# Usage: ./install.sh [--dry-run] [--with-mcp] [-h|--help]
#   --dry-run   print every action, change nothing
#   --with-mcp  also register the caveman-shrink MCP server (user scope)
#
# Idempotent: safe to re-run. Existing files are backed up to
# ~/.claude/backup-ostype-<timestamp>/ before being overwritten.
set -euo pipefail

DRY_RUN=0
WITH_MCP=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --with-mcp) WITH_MCP=1 ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

BUNDLE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="$HOME/.claude"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$CLAUDE_DIR/backup-ostype-$TS"

AGENTS=(ostype tylead tyson nova marco warden documenter auditor)
SKILLS=(ooda cynefin rice moscow retro premortem swot security-audit 5whys feynman
        issue-triage git-commit pdf xlsx docx skill-creator redteam pr-review)

log()  { printf '==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }

# run <cmd...>: execute, or just echo in dry-run mode.
run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

# run_soft <description> <cmd...>: like run, but a failure only warns.
run_soft() {
  local desc="$1"; shift
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[dry-run] %s\n' "$*"
  else
    "$@" || echo "WARN: $desc failed (continuing)"
  fi
}

# backup <path>: copy an existing file/dir into the backup dir, preserving its path under ~/.claude.
backup() {
  local src="$1"
  [ -e "$src" ] || return 0
  local rel="${src#"$CLAUDE_DIR"/}"
  run mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
  run cp -a "$src" "$BACKUP_DIR/$rel"
}

# ---------------------------------------------------------------- 1. prereqs
check_prereqs() {
  log "Step 1: checking prerequisites (warnings only)"
  local tool
  for tool in node bun git rsync gh docker strix claude; do
    command -v "$tool" >/dev/null 2>&1 || warn "'$tool' not found on PATH"
  done
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' \
      || warn "python3 is older than 3.10"
  else
    warn "'python3' not found on PATH"
  fi
  if ! command -v rsync >/dev/null 2>&1 && [ "$DRY_RUN" -eq 0 ]; then
    echo "rsync is required for this installer." >&2
    exit 1
  fi
}

# ---------------------------------------------------------------- 2. backup
backup_existing() {
  log "Step 2: backing up existing config to $BACKUP_DIR (only if present)"
  backup "$CLAUDE_DIR/settings.json"
  backup "$CLAUDE_DIR/CLAUDE.md"
  backup "$CLAUDE_DIR/RTK.md"
  local a s
  for a in "${AGENTS[@]}"; do backup "$CLAUDE_DIR/agents/$a.md"; done
  for s in "${SKILLS[@]}"; do backup "$CLAUDE_DIR/skills/$s"; done
}

# ---------------------------------------------------------------- 3. rtk
install_rtk() {
  log "Step 3: rtk"
  if command -v rtk >/dev/null 2>&1; then
    echo "rtk already on PATH: $(command -v rtk)"
  elif [ -f "$BUNDLE/bin/rtk" ] && [ -f "$BUNDLE/bin/ARCH" ] \
       && [ "$(tr -d '[:space:]' < "$BUNDLE/bin/ARCH")" = "$(uname -m)" ]; then
    run mkdir -p "$HOME/.local/bin"
    run cp "$BUNDLE/bin/rtk" "$HOME/.local/bin/rtk"
    run chmod +x "$HOME/.local/bin/rtk"
    case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) warn "~/.local/bin is not on PATH" ;; esac
  else
    warn "bundled rtk does not match this machine ($(uname -m)); install upstream: https://github.com/rtk-ai/rtk (see its README for install instructions)"
  fi
  if [ -f "$BUNDLE/rtk/filters.toml" ]; then
    run mkdir -p "$HOME/.config/rtk"
    [ -e "$HOME/.config/rtk/filters.toml" ] && run cp -a "$HOME/.config/rtk/filters.toml" "$HOME/.config/rtk/filters.toml.bak-$TS"
    run cp "$BUNDLE/rtk/filters.toml" "$HOME/.config/rtk/filters.toml"
  fi
}

# ---------------------------------------------------------------- 4. files
install_files() {
  log "Step 4: agents, skills, hooks, CLAUDE.md"
  run mkdir -p "$CLAUDE_DIR/agents" "$CLAUDE_DIR/skills" "$CLAUDE_DIR/hooks"
  run rsync -a "$BUNDLE/agents/" "$CLAUDE_DIR/agents/"
  run rsync -a "$BUNDLE/skills/" "$CLAUDE_DIR/skills/"
  run rsync -a "$BUNDLE/hooks/" "$CLAUDE_DIR/hooks/"
  run cp "$BUNDLE/claude/RTK.md" "$CLAUDE_DIR/RTK.md"
  if [ -f "$CLAUDE_DIR/CLAUDE.md" ]; then
    if grep -qxF '@RTK.md' "$CLAUDE_DIR/CLAUDE.md"; then
      echo "CLAUDE.md already references @RTK.md"
    elif [ "$DRY_RUN" -eq 1 ]; then
      echo "[dry-run] append '@RTK.md' to $CLAUDE_DIR/CLAUDE.md"
    else
      printf '\n@RTK.md\n' >> "$CLAUDE_DIR/CLAUDE.md"
    fi
  else
    run cp "$BUNDLE/claude/CLAUDE.md" "$CLAUDE_DIR/CLAUDE.md"
  fi
}

# ---------------------------------------------------------------- 5. settings
render_settings() {
  log "Step 5: rendering settings.json (__HOME__ -> $HOME)"
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] sed \"s#__HOME__#$HOME#g\" settings.template.json > $CLAUDE_DIR/settings.json"
  else
    sed "s#__HOME__#$HOME#g" "$BUNDLE/settings.template.json" > "$CLAUDE_DIR/settings.json"
  fi
}

# ---------------------------------------------------------------- 6. plugins
install_plugins() {
  log "Step 6: plugins (caveman, TokenEconomizer)"
  if ! command -v claude >/dev/null 2>&1; then
    warn "'claude' not found; skipping plugin install. Re-run after installing Claude Code."
    return 0
  fi
  run_soft "caveman marketplace add" claude plugin marketplace add JuliusBrussee/caveman
  run_soft "caveman install" claude plugin install caveman@caveman

  local te_dir="$HOME/.local/share/TokenEconomizer"
  if [ ! -d "$te_dir" ]; then
    run mkdir -p "$HOME/.local/share"
    run_soft "TokenEconomizer clone" git clone https://github.com/microsoft/TokenEconomizer.git "$te_dir"
  fi
  run_soft "TokenEconomizer marketplace add" claude plugin marketplace add "$te_dir"
  run_soft "TokenEconomizer install" claude plugin install tokeneconomizer@tokeneconomizer
}

# ---------------------------------------------------------------- 7/8. extras
finish_extras() {
  log "Step 7: caveman default mode"
  if [ ! -e "$CLAUDE_DIR/.caveman-active" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "[dry-run] echo full > $CLAUDE_DIR/.caveman-active"
    else
      echo full > "$CLAUDE_DIR/.caveman-active"
    fi
  fi
  if [ "$WITH_MCP" -eq 1 ]; then
    log "Step 8: caveman-shrink MCP server"
    if command -v claude >/dev/null 2>&1; then
      run_soft "caveman-shrink mcp add" claude mcp add --scope user caveman-shrink -- npx -y caveman-shrink
    else
      warn "'claude' not found; skipping MCP server"
    fi
  fi
}

# ---------------------------------------------------------------- 9. next steps
next_steps() {
  cat <<EOF

==> Done$([ "$DRY_RUN" -eq 1 ] && echo " (dry run, nothing was changed)").
Backups (if any): $BACKUP_DIR

Next steps:
  1. Log in to Claude Code:        claude        (follow the login prompt)
  2. Log in to GitHub CLI:         gh auth login
  3. Set up Strix for Warden:      install Strix + Docker, set its LLM key/config
                                   (see https://github.com/usestrix/strix), then run: strix --help
  4. Verify the team:              claude --agent ostype
                                   then type /agents and confirm ostype, tylead,
                                   tyson, nova, marco, warden, documenter, auditor
EOF
}

main() {
  check_prereqs
  backup_existing
  install_rtk
  install_files
  render_settings
  install_plugins
  finish_extras
  next_steps
}

main
